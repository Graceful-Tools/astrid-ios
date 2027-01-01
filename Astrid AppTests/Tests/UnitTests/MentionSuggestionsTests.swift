//  MentionSuggestionsTests.swift
//  ADEV-1046: the @ / # / ! popup's rows are astrid-core's `mentionCandidates` (core ADEV-1041),
//  reached by every iOS and Mac composer through `MentionSuggestions`. These check the app's
//  models go in the way the core reads them.

import AstridCore
import XCTest
@testable import Astrid_App

final class MentionSuggestionsTests: XCTestCase {

    private func user(_ id: String, _ name: String, agent: Bool = false) -> User {
        var person = User(id: id, email: "\(id)@x.io", name: name, image: nil)
        person.isAIAgent = agent
        return person
    }

    private func member(_ person: User, of listId: String) -> ListMember {
        ListMember(id: "lm-\(person.id)", listId: listId, userId: person.id, role: "member", user: person)
    }

    private var work: TaskList {
        var list = TaskList(id: "l1", name: "Work")
        list.owner = user("owen", "Owen")
        list.listMembers = [member(user("dana", "Dana"), of: "l1")]
        return list
    }

    private var plan: Task {
        var task = Task(id: "t1", title: "Plan", completed: false)
        task.listIds = ["l1"]
        task.creator = user("carol", "Carol")
        task.assignee = user("me", "Me")
        return task
    }

    /// The agent, the creator, then the list's people; never the reader. The comment box used to
    /// build this as an unordered dictionary, and the shared composers from every list.
    func test_ADEV1046_aTasksPeopleComeInTheCoresOrder() {
        let rows = MentionSuggestions.rows(kind: .mention, query: "", task: plan, listId: nil,
                                           tasks: [], lists: [work, TaskList(id: "l2", name: "Other")],
                                           agents: [user("ai-agent-astrid", "Astrid", agent: true)], me: "me")
        XCTAssertEqual(rows.map(\.id), ["ai-agent-astrid", "carol", "owen", "dana"])
        XCTAssertEqual(rows.first?.isAgent, true)
    }

    /// A `/members` fetch for the box's list counts even before the cached list carries it.
    func test_ADEV1046_aFetchedMemberIsOffered() {
        let rows = MentionSuggestions.rows(kind: .mention, query: "ev", task: nil, listId: "l1",
                                           members: [member(user("eve", "Eve"), of: "l1")],
                                           tasks: [], lists: [work], agents: [], me: "me")
        XCTAssertEqual(rows.map(\.label), ["Eve"])
    }

    /// ADEV-1692: somebody on the list only through its project is offered, after the list's own
    /// people; the people of another project are not.
    func test_ADEV1692_aProjectsPeopleAreOfferedOnItsLists() {
        var list = work
        list.projectId = "p1"
        let launch = Project(id: "p1", name: "Launch", owner: user("pia", "Pia"), members: [
            ProjectMember(id: "pm1", userId: "dana", role: "member", user: user("dana", "Dana")),
            ProjectMember(id: "pm2", userId: "mia", role: "member", user: user("mia", "Mia")),
        ])
        let other = Project(id: "p2", name: "Elsewhere", owner: user("eve", "Eve"))
        let rows = MentionSuggestions.rows(kind: .mention, query: "", task: plan, listId: nil,
                                           tasks: [], lists: [list], projects: [launch, other],
                                           agents: [], me: "me")
        XCTAssertEqual(rows.map(\.id), ["carol", "owen", "dana", "pia", "mia"])
    }

    /// ADEV-1692: a guest on one list cannot see its project. The people are the ones the list's own
    /// member read named, and no address is shown for them (R9).
    func test_ADEV1692_aGuestIsOfferedTheProjectsPeopleWithoutAddresses() throws {
        var list = work
        list.projectId = "p1"
        let roster = try JSONDecoder().decode(ProjectPeople.Roster.self, from: Data("""
        {"projectName":"Launch","onlyOnList":[],"canAddToList":false,"canAddToProject":false,
         "fromProject":[{"userId":"mia","role":"member","projectRole":"member","adminOnList":false,
          "listRoleChoices":[],"canRemove":false,"projectRoleChoices":[],"canRemoveFromProject":false,
          "initials":"M","user":{"id":"mia","name":"Mia","email":"mia@x.io"}}]}
        """.utf8))
        let rows = MentionSuggestions.rows(kind: .mention, query: "mi", task: plan, listId: nil,
                                           tasks: [], lists: [list], projects: [], rosters: ["l1": roster],
                                           agents: [], me: "me")
        XCTAssertEqual(rows.map(\.label), ["Mia"])
        XCTAssertNil(rows.first?.secondary)
    }

    /// Ten real lists at most; saved filters and status columns are not lists you can name.
    func test_ADEV1046_listsAreRealOnesTenAtMost() {
        var lists = (0..<12).map { TaskList(id: "l\($0)", name: "List \($0)") }
        var filter = TaskList(id: "today", name: "Today"); filter.isVirtual = true
        var column = TaskList(id: "ready", name: "Ready"); column.listType = "status"
        lists += [filter, column]
        let rows = MentionSuggestions.rows(kind: .list, query: "", task: nil, listId: nil,
                                           tasks: [], lists: lists, agents: [], me: nil)
        XCTAssertEqual(rows.map(\.id), (0..<10).map { "l\($0)" })
    }

    /// The open list first, unfinished before finished, newest edit first — a task never edited
    /// counting from when it was made.
    func test_ADEV1046_tasksFromTheOpenListFirstThenUnfinishedThenNewest() {
        func task(_ id: String, list: String, done: Bool = false, minutes: Double, edited: Bool = true) -> Task {
            var row = Task(id: id, title: "Buy \(id)", completed: done)
            row.listIds = [list]
            let stamp = Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
            if edited { row.updatedAt = stamp } else { row.createdAt = stamp }
            return row
        }
        let tasks = [task("a", list: "other", minutes: 9),
                     task("b", list: "l1", done: true, minutes: 8),
                     task("c", list: "l1", minutes: 1),
                     task("d", list: "l1", minutes: 5, edited: false)]
        let rows = MentionSuggestions.rows(kind: .task, query: "buy", task: nil, listId: "l1",
                                           tasks: tasks, lists: [work, TaskList(id: "other", name: "Elsewhere")],
                                           agents: [], me: nil)
        XCTAssertEqual(rows.map(\.id), ["d", "c", "b", "a"])
        XCTAssertEqual(rows.map(\.secondary), ["Work", "Work", "Work", "Elsewhere"])
    }
}
