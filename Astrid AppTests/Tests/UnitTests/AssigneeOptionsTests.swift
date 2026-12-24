//  AssigneeOptionsTests.swift
//  Regression guard for Task 1484ea4a — "iOS Quick assignment picker on board view doesn't list
//  ai agents. It should make sure you reuse the same assignment as in task details and list
//  view. Code reuse please."
//
//  The three surfaces all render `InlineAssigneePicker`, but the picker built its option list
//  inline in a computed property, so "who can this be assigned to" was a view detail rather than
//  a rule — untestable, and free to behave differently depending on what the surrounding screen
//  happened to have loaded. The board is the surface that shows it, because it is the one you
//  can reach without another picker having populated the agent cache first.
//
//  The Mac already states this as data (`MacAssigneeOptions.build`). This is iOS getting the
//  same treatment so the two platforms, and the three iOS surfaces, cannot drift.
//
//  Since AITD-461 the rule is astrid-core's `assigneeOptions` (CONTRACTS D47), which both apps
//  ask through `AssigneePicks`; these run, unchanged, against a seeded in-memory core.

import XCTest
@testable import Astrid_App

final class AssigneeOptionsTests: XCTestCase {

    private func user(_ id: String, _ name: String, agent: Bool = false) -> User {
        var u = User(id: id, email: "\(id)@astrid.cc", name: name, image: nil)
        u.isAIAgent = agent
        return u
    }

    /// The people the core offers — iOS's `AssigneeOptions.build`, asked of astrid-core.
    private func build(availableLists: [TaskList], taskListIds: [String], discoveredUsers: [User] = [],
                       aiAgents: [User], currentUser: User?) -> [User] {
        let session = try! CoreBoardFixture.session(lists: availableLists, projects: [])
        let question = AssigneeQuestion(listIds: taskListIds, discovered: discoveredUsers,
                                        agents: aiAgents, currentUser: currentUser)
        return try! CoreRowsFixture.wait(session, question.command, as: AssigneeAnswer.self).people
    }

    /// A roster of people, as one list carrying them.
    private func build(roster: [User], aiAgents: [User], currentUser: User?) -> [User] {
        var carrier = TaskList(id: "roster", name: "Roster")
        carrier.listMembers = roster.map { ListMember(id: "lm-\($0.id)", listId: "roster", userId: $0.id, role: "MEMBER", user: $0) }
        return build(availableLists: [carrier], taskListIds: ["roster"], aiAgents: aiAgents, currentUser: currentUser)
    }

    private func list(_ id: String, owner: User?, members: [User]) -> TaskList {
        var l = TaskList(id: id, name: "List \(id)")
        l.owner = owner
        l.listMembers = members.map { ListMember(id: "lm-\($0.id)", listId: id, userId: $0.id, role: "MEMBER", user: $0) }
        return l
    }

    // MARK: - AITD-413 — "Cannot assign tasks when offline"

    /// A list rehydrated from CoreData on an offline cold launch RESOLVES, but knows nobody:
    /// `CDTaskList` did not persist `owner` or `listMembers`, and `discoveredUsers` is empty
    /// because the user search throws with no network. The existing fallback only fired when
    /// the task's lists were missing entirely, so this case fell between the two and the picker
    /// came up with `Unassigned` and nothing else — you could not assign a task to YOURSELF.
    ///
    /// The invariant: you are always an option, because a task you can open is a task you can
    /// take.
    func testAITD413ListThatResolvesButKnowsNobodyStillOffersYou() {
        let me = user("me", "Jon")
        let cachedOffline = TaskList(id: "list-1", name: "Groceries")  // no owner, no members

        let options = build(availableLists: [cachedOffline],
                                            taskListIds: ["list-1"],
                                            aiAgents: [],
                                            currentUser: me)

        XCTAssertTrue(options.contains { $0.id == me.id },
                      "offline the picker offered nobody at all — you could not even assign to yourself")
    }

    /// The fallback must not fire when the list DOES carry people. Adding yourself to a list you
    /// are not a member of would offer an assignment the server will refuse.
    func testAITD413YouAreNotAddedToAListThatAlreadyHasARoster() {
        let me = user("me", "Jon")
        let dana = user("dana", "Dana")

        let options = build(availableLists: [list("list-1", owner: dana, members: [])],
                                            taskListIds: ["list-1"],
                                            aiAgents: [],
                                            currentUser: me)

        XCTAssertEqual(options.map(\.id), ["dana"],
                       "a hydrated roster is the answer; the fallback is only for an empty one")
    }

    // MARK: - ADEV-1190: on a list, the agents added to it, nobody else

    /// The pickers offered every connected agent on the account: on a list with Claude and Muse, Jon
    /// saw Codex and Custom Agent too. An agent is offered only where it is a member of the task's
    /// list; a task on no list offers the connected ones. Quick add, task details and the quick task
    /// update all ask this question.
    func testADEV1190AnAgentIsOfferedOnlyWhereItIsAMember() {
        func agent(_ id: String, connected: Bool) -> User {
            var agent = user(id, id, agent: true)
            agent.isConnected = connected
            return agent
        }
        let me = user("me", "Jon")
        let agents = [agent("claude", connected: true), agent("codex", connected: true),
                      agent("muse", connected: false), agent("neo", connected: false)]
        let lists = [list("l", owner: me, members: [user("claude", "claude", agent: true),
                                                    user("muse", "muse", agent: true)]),
                     list("other", owner: me, members: [user("codex", "codex", agent: true)])]

        XCTAssertEqual(build(availableLists: lists, taskListIds: ["l"], aiAgents: agents, currentUser: me).map(\.id),
                       ["claude", "muse", "me"])
        XCTAssertEqual(build(availableLists: lists, taskListIds: [], aiAgents: agents, currentUser: me).map(\.id),
                       ["claude", "codex", "me"], "a task on no list")
    }

    // MARK: - THE BUG

    /// Agents belong in the list even when the task's lists resolve to nothing — which is the
    /// board's case: its cards carry a project list plus a status list, and neither has to be
    /// present in whatever `availableLists` the surface handed over.
    func testAgentsAreOfferedEvenWhenTheTasksListsAreNotLoaded() {
        let agent = user("agent-claude", "Claude", agent: true)

        let options = build(availableLists: [],
                                            taskListIds: ["project-list", "status-doing"],
                                            aiAgents: [agent],
                                            currentUser: user("me", "Jon"))

        XCTAssertTrue(options.contains { $0.id == "agent-claude" },
                      "the board could not offer an AI agent at all — the whole task")
    }

    func testTask8ffe30ceScopedSearchUsersFillOptionsBeforeListsLoad() {
        let teammate = user("dana", "Dana")

        let options = build(
            availableLists: [TaskList(id: "project-list", name: "Project")],
            taskListIds: ["project-list", "status-doing"],
            discoveredUsers: [teammate],
            aiAgents: [],
            currentUser: user("me", "Jon"))

        XCTAssertTrue(options.contains { $0.id == teammate.id },
                      "the board discarded members returned by its scoped assignee search")
    }

    /// And when they ARE loaded, agents still come through alongside the members.
    func testAgentsAndMembersAreBothOffered() {
        let me = user("me", "Jon")
        let mate = user("dana", "Dana")
        let agent = user("agent-claude", "Claude", agent: true)
        let l = list("project-list", owner: me, members: [mate, agent])

        let options = build(availableLists: [l],
                                            taskListIds: ["project-list"],
                                            aiAgents: [agent],
                                            currentUser: me)

        XCTAssertEqual(Set(options.map(\.id)), ["me", "dana", "agent-claude"])
    }

    // MARK: - The order, which all three surfaces now share

    /// Agents first, then you, then everyone else by name. This was already the picker's rule;
    /// stating it here is what stops one surface sorting differently.
    func testAgentsComeFirstThenYouThenTheRestByName() {
        let me = user("me", "Jon")
        let agents = [user("agent-b", "Beta", agent: true), user("agent-a", "Alpha", agent: true)]
        let options = build(
            availableLists: [list("l", owner: me, members: [user("zoe", "Zoe"), user("amy", "Amy")] + agents)],
            taskListIds: ["l"],
            aiAgents: agents,
            currentUser: me)

        XCTAssertEqual(options.map(\.id), ["agent-a", "agent-b", "me", "amy", "zoe"])
    }

    /// A task with no lists at all still offers you — otherwise "My Tasks" has an empty picker.
    func testATaskWithNoListsStillOffersYou() {
        let me = user("me", "Jon")
        let options = build(availableLists: [], taskListIds: [],
                                            aiAgents: [], currentUser: me)
        XCTAssertEqual(options.map(\.id), ["me"])
    }

    /// The same person on two of the task's lists appears once.
    func testAPersonOnTwoListsIsOfferedOnce() {
        let me = user("me", "Jon")
        let dana = user("dana", "Dana")
        let options = build(
            availableLists: [list("a", owner: me, members: [dana]), list("b", owner: me, members: [dana])],
            taskListIds: ["a", "b"], aiAgents: [], currentUser: me)
        XCTAssertEqual(options.filter { $0.id == "dana" }.count, 1)
    }

    // MARK: - AITD-401: the order is a contract with the web, not a preference

    /// astrid-web `components/priority-assignee-picker.tsx` says it outright:
    /// "Sort users: AI agents first, then current user, then alphabetically".
    /// This is the whole rule in one assertion, so a change here is a change to three platforms.
    func testAITD401_TheOrderIsAgentsThenYouThenEveryoneAlphabetically() {
        let me = user("me", "Zoe")
        let agents = [user("agent-codex", "Codex", agent: true),
                      user("agent-claude", "Claude", agent: true)]
        let options = build(
            roster: [user("u-adam", "Adam"), me, user("u-bea", "Bea")] + agents,
            aiAgents: agents,
            currentUser: me)

        XCTAssertEqual(options.map(\.id),
                       ["agent-claude", "agent-codex", "me", "u-adam", "u-bea"],
                       "AITD-401: agents (alphabetical) → you → everyone else (alphabetical)")
    }

    /// Two people with the same display name must not swap places between launches — the option
    /// list is built from a dictionary, whose iteration order is not stable.
    func testAITD401_TheOrderIsStableWhenTwoPeopleShareAName() {
        let options = build(
            roster: [user("u-zzz", "Sam"), user("u-aaa", "Sam")],
            aiAgents: [], currentUser: nil)
        XCTAssertEqual(options.map(\.id), ["u-aaa", "u-zzz"], "id breaks the tie")
    }

    /// The same person can arrive twice — a member row the server never hydrated, and the same
    /// id again with a real name. Taking whichever came last would put a bare id where a name
    /// belongs.
    func testAITD401_AHydratedRecordBeatsABareOneWhicheverArrivesFirst() {
        let bare = User(id: "u1", email: nil, name: nil, image: nil)
        let full = user("u1", "Henry Tsai")

        for roster in [[bare, full], [full, bare]] {
            let options = build(roster: roster, aiAgents: [], currentUser: nil)
            XCTAssertEqual(options.count, 1)
            XCTAssertEqual(options.first?.name, "Henry Tsai",
                           "AITD-401: the record with a name wins regardless of arrival order")
        }
    }
}
