//  MacAutocompleteTests.swift
//  Regression for task cc67a3a5 — @/#/! trigger detection + insertion.

import XCTest
@testable import Astrid_Mac

final class MacAutocompleteTests: XCTestCase {

    func testDetectsMentionAtStart() {
        let hit = MacAutocomplete.detectTrigger(in: "@jo")
        XCTAssertEqual(hit, MacAutocompleteHit(kind: .mention, triggerOffset: 0, search: "jo"))
    }

    func testDetectsListAfterWhitespace() {
        let hit = MacAutocomplete.detectTrigger(in: "hey #wor")
        XCTAssertEqual(hit?.kind, .list)
        XCTAssertEqual(hit?.search, "wor")
    }

    func testRightmostTriggerWins() {
        let hit = MacAutocomplete.detectTrigger(in: "@bob then !ta")
        XCTAssertEqual(hit?.kind, .task)
        XCTAssertEqual(hit?.search, "ta")
    }

    func testNoTriggerWhenSpaceAfter() {
        XCTAssertNil(MacAutocomplete.detectTrigger(in: "email me@ later"))
    }

    func testTriggerMustFollowWhitespace() {
        // '#' glued to a word (no leading space) is not a trigger.
        XCTAssertNil(MacAutocomplete.detectTrigger(in: "issue#42"))
    }

    /// AITD-657: detection is astrid-core's `mentionTrigger`. An invalid last `@` opens nothing
    /// (the core used to reach back to the `@` at 0), and the offset stays a CHARACTER offset
    /// even though the core counts UTF-16 — an emoji is one character, two units.
    func testAITD657_detectionIsTheCoresAndOffsetsAreCharacters() {
        XCTAssertNil(MacAutocomplete.detectTrigger(in: "@jo@b"))
        XCTAssertEqual(MacAutocomplete.detectTrigger(in: "🎉 #bu"),
                       MacAutocompleteHit(kind: .list, triggerOffset: 2, search: "bu"))
        let hit = MacAutocomplete.detectTrigger(in: "🎉 #bu")!
        XCTAssertEqual(MacAutocomplete.insert(label: "Work", id: "l", into: "🎉 #bu", hit: hit),
                       "🎉 #[Work](l) ")
    }

    /// The token becomes the reference iOS sends, not plain "#Work" — a plain label draws no pill
    /// and reaches nobody (CONTRACTS D23; Jon 2026-10-03: on disagreement follow iOS).
    func testInsertReplacesToken() {
        let hit = MacAutocomplete.detectTrigger(in: "hey #wor")!
        XCTAssertEqual(MacAutocomplete.insert(label: "Work", id: "l-work", into: "hey #wor", hit: hit),
                       "hey #[Work](l-work) ")
    }

    // Shared suggestion builder (chat + task-detail comments) — Task eda86d23. Who and what is
    // astrid-core's `mentionCandidates` since ADEV-1046, the answer iOS draws.
    private func suggestions(_ text: String, tasks: [Task] = [], lists: [TaskList] = []) -> [MacAutocomplete.Suggestion] {
        MacAutocomplete.suggestions(for: MacAutocomplete.detectTrigger(in: text)!, task: nil, listId: nil,
                                    members: [], lists: lists, tasks: tasks, projects: [], rosters: [:],
                                    agents: [], me: nil)
    }

    /// The Mac dropped completed tasks; the core keeps them, after the unfinished ones (iOS).
    func testADEV1046_taskSuggestionsMatchTheQueryWithCompletedLast() {
        let tasks = [Task(id: "1", title: "Buy milk", completed: false),
                     Task(id: "2", title: "Buy bread", completed: true),
                     Task(id: "3", title: "Call bank", completed: false)]
        let s = suggestions("see !buy", tasks: tasks)
        XCTAssertEqual(s.map(\.label), ["Buy milk", "Buy bread"])
        XCTAssertEqual(s.map(\.icon), ["circle", "checkmark.circle"])
    }

    /// The Mac offered six of each; the core's limits are fifteen tasks and ten lists.
    func testADEV1046_theCoresLimitsNotSix() {
        let tasks = (0..<20).map { Task(id: "\($0)", title: "task \($0)", completed: false) }
        XCTAssertEqual(suggestions("!task", tasks: tasks).count, 15)
        let lists = (0..<12).map { TaskList(id: "l\($0)", name: "List \($0)") }
        XCTAssertEqual(suggestions("#list", lists: lists).count, 10)
    }
}
