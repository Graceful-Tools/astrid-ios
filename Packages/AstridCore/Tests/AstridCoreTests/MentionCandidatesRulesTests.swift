import AstridCore
import XCTest

/// ADEV-1046 (core ADEV-1041, `design/EXCEPTIONS.md` AP3): who and what the `@` / `#` / `!` popup
/// offers is astrid-core's `mentionCandidates` rule, not three Swift builders. Cases from the
/// core-owned fixture `contracts/fixtures/mention-candidates.json`, asked through the pinned binary.
final class MentionCandidatesRulesTests: XCTestCase {

    private func person(_ id: String, _ name: String, agent: Bool = false) -> MentionUserInput {
        MentionUserInput(id: id, name: name, email: "\(id)@x.io", isAIAgent: agent)
    }

    private var work: MentionListInput {
        MentionListInput(id: "l1", name: "Work",
                         owner: person("owen", "Owen"),
                         listMembers: [MentionMemberInput(userId: "dana", role: "member",
                                                          user: person("dana", "Dana"))],
                         admins: [person("carol", "Carol")])
    }

    private func ask(_ kind: MentionCandidate.Kind, _ query: String) throws -> [MentionCandidate] {
        try CoreRules.mentionCandidates(
            kind: kind, query: query,
            task: MentionTaskInput(id: "t1", title: "Plan", listIds: ["l1"],
                                   creator: person("carol", "Carol"), assignee: person("me", "Me")),
            lists: [work],
            users: [person("ai-agent-astrid", "Astrid", agent: true), person("me", "Me")],
            me: "me")
    }

    /// The agent, then the creator, then each list's people — never the reader.
    func test_ADEV1046_mentionsAreTheAgentThenTheTasksPeopleNeverTheReader() throws {
        let rows = try ask(.mention, "")
        XCTAssertEqual(rows.map(\.id), ["ai-agent-astrid", "carol", "owen", "dana"])
        XCTAssertEqual(rows.map(\.isAgent), [true, false, false, false])
        XCTAssertEqual(rows[1].secondary, "carol@x.io")
        XCTAssertEqual(rows.map(\.kind), Array(repeating: .mention, count: 4))
    }

    func test_ADEV1046_whatWasTypedMatchesANameInAnyCaseOrAnEmail() throws {
        XCTAssertEqual(try ask(.mention, "DA").map(\.label), ["Dana"])
        XCTAssertEqual(try ask(.mention, "owen@").map(\.label), ["Owen"])
        XCTAssertEqual(try ask(.mention, "me"), [], "the reader is never offered, even when typed")
    }

    /// ADEV-1692 (core ADEV-1690), the fixture's `mention/a-list-in-a-project-…` cases: Pia owns the
    /// list's project, Mia is in it, Dana is on both, and nobody from another project is offered.
    private func askThroughProject(_ query: String, projects: Bool = true) throws -> [MentionCandidate] {
        func seat(_ id: String, _ name: String) -> MentionMemberInput {
            MentionMemberInput(userId: id, role: "member", user: person(id, name))
        }
        let list = MentionListInput(id: "l1", name: "Work", projectId: "p1", owner: person("owen", "Owen"),
                                    listMembers: [seat("dana", "Dana")], admins: [person("carol", "Carol")])
        let launch = MentionProjectInput(id: "p1", name: "Launch", owner: person("pia", "Pia"),
                                         members: [seat("dana", "Dana"), seat("mia", "Mia"), seat("me", "Me")])
        let elsewhere = MentionProjectInput(id: "p2", name: "Elsewhere", owner: person("eve", "Eve"))
        return try CoreRules.mentionCandidates(
            kind: .mention, query: query,
            task: MentionTaskInput(id: "t1", title: "Plan", listIds: ["l1"],
                                   creator: person("carol", "Carol"), assignee: person("me", "Me")),
            lists: [list], projects: projects ? [launch, elsewhere] : [],
            users: [person("ai-agent-astrid", "Astrid", agent: true), person("me", "Me")], me: "me")
    }

    func test_ADEV1692_theProjectsPeopleComeAfterTheListsOwnEachOnce() throws {
        XCTAssertEqual(try askThroughProject("").map(\.id),
                       ["ai-agent-astrid", "carol", "owen", "dana", "pia", "mia"])
        XCTAssertEqual(try askThroughProject("mi").map(\.id), ["mia"])
        XCTAssertEqual(try askThroughProject("", projects: false).map(\.id),
                       ["ai-agent-astrid", "carol", "owen", "dana"])
    }

    private var manyLists: [MentionListInput] {
        (0..<12).map { MentionListInput(id: "l\($0)", name: "List \($0)") }
            + [MentionListInput(id: "today", name: "Today", isVirtual: true),
               MentionListInput(id: "ready", name: "Ready", listType: "status")]
    }

    func test_ADEV1046_listsAreRealOnesTenAtMost_theQueryNarrowingBeforeTheLimit() throws {
        let task = MentionTaskInput(id: "t1", title: "Plan")
        let all = try CoreRules.mentionCandidates(kind: .list, query: "", task: task, lists: manyLists)
        XCTAssertEqual(all.map(\.id), (0..<10).map { "l\($0)" })
        let narrowed = try CoreRules.mentionCandidates(kind: .list, query: "list 1", task: task, lists: manyLists)
        XCTAssertEqual(narrowed.map(\.label), ["List 1", "List 10", "List 11"])
    }

    func test_ADEV1046_aListsSharingIsItsSecondaryLine() throws {
        let rows = try CoreRules.mentionCandidates(
            kind: .list, query: "", task: MentionTaskInput(id: "t1", title: "Plan"),
            lists: [MentionListInput(id: "a", name: "Alone", privacy: "PRIVATE"),
                    MentionListInput(id: "s", name: "Team", privacy: "SHARED"),
                    MentionListInput(id: "p", name: "Open", privacy: "PUBLIC")])
        XCTAssertEqual(rows.map(\.secondary), [nil, "Shared", "Public"])
    }

    private func stamp(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// The open list first, unfinished before finished, newest edit first.
    func test_ADEV1046_tasksFromTheOpenListFirstUnfinishedFirstNewestFirst() throws {
        let tasks = [
            MentionTaskInput(id: "a", title: "Buy apples", listIds: ["other"], updatedAt: stamp("2026-09-01T00:00:00Z")),
            MentionTaskInput(id: "b", title: "Buy bread", completed: true, listIds: ["l1"], updatedAt: stamp("2026-09-05T00:00:00Z")),
            MentionTaskInput(id: "c", title: "Buy cheese", listIds: ["l1"], updatedAt: stamp("2026-09-02T00:00:00Z")),
            MentionTaskInput(id: "d", title: "Buy dates", listIds: ["l1"], updatedAt: stamp("2026-09-04T00:00:00Z")),
            MentionTaskInput(id: "e", title: "Sell eggs", listIds: ["l1"], updatedAt: stamp("2026-09-06T00:00:00Z")),
        ]
        let rows = try CoreRules.mentionCandidates(
            kind: .task, query: "buy", task: MentionTaskInput(id: "t1", title: "Plan"),
            lists: [MentionListInput(id: "l1", name: "Groceries"), MentionListInput(id: "other", name: "Elsewhere")],
            tasks: tasks, selectedListId: "l1")
        XCTAssertEqual(rows.map(\.id), ["d", "c", "b", "a"])
        XCTAssertEqual(rows.map(\.secondary), ["Groceries", "Groceries", "Groceries", "Elsewhere"])
        XCTAssertEqual(rows.map(\.completed), [false, false, true, false])
    }

    func test_ADEV1046_fifteenTasksAtMost_theOpenListFillingThemFirst() throws {
        var tasks = (0..<20).map { index in
            MentionTaskInput(id: String(format: "c%02d", index), title: "Chore \(index)", listIds: ["l1"],
                             updatedAt: stamp(String(format: "2026-09-01T00:%02d:00Z", index)))
        }
        tasks.append(MentionTaskInput(id: "far", title: "Chore far", listIds: ["other"],
                                      updatedAt: stamp("2026-09-09T00:00:00Z")))
        let rows = try CoreRules.mentionCandidates(
            kind: .task, query: "chore", task: MentionTaskInput(id: "t1", title: "Plan"),
            lists: [MentionListInput(id: "l1", name: "Groceries")], tasks: tasks, selectedListId: "l1")
        XCTAssertEqual(rows.map(\.id), (5..<20).reversed().map { String(format: "c%02d", $0) })
    }

    func test_ADEV1046_noOpenListOrdersEverythingByStateThenEdit() throws {
        let rows = try CoreRules.mentionCandidates(
            kind: .task, query: "", task: MentionTaskInput(id: "t1", title: "Plan"),
            tasks: [MentionTaskInput(id: "old", title: "Old", updatedAt: stamp("2026-09-01T00:00:00Z")),
                    MentionTaskInput(id: "done", title: "Done", completed: true, updatedAt: stamp("2026-09-09T00:00:00Z")),
                    MentionTaskInput(id: "new", title: "New", updatedAt: stamp("2026-09-02T00:00:00Z"))])
        XCTAssertEqual(rows.map(\.id), ["new", "old", "done"])
        XCTAssertEqual(rows.map(\.secondary), [nil, nil, nil])
    }
}
