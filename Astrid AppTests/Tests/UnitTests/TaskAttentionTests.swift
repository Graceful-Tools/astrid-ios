//  TaskAttentionTests.swift
//  Stuck task escalation (astrid-web docs/specs/STUCK_TASK_ESCALATION.md): what a board does with
//  the reason the server puts on a task it moved to the Inbox for a person.

import XCTest
@testable import Astrid_App

final class TaskAttentionTests: XCTestCase {
    private let escalatedAt = Date(timeIntervalSince1970: 1_796_040_000)

    private func task(_ id: String, reason: String? = nil, at: Date? = nil,
                      role: String? = nil, completed: Bool = false) -> Task {
        var t = Task(id: id, title: id, completed: completed)
        t.statusRole = role
        t.attentionReason = reason
        t.attentionAt = at
        return t
    }

    func testAttentionAnswersOnlyForAnOpenInboxCardWithAKnownReason() {
        XCTAssertEqual(TaskAttention.reason(of: task("a", reason: "agent_stalled")), .agentStalled)
        XCTAssertEqual(TaskAttention.reason(of: task("a", reason: "agent_wake_capped")), .agentWakeCapped)
        // Moved on without the server's clear reaching this copy: nothing is drawn.
        XCTAssertNil(TaskAttention.reason(of: task("a", reason: "agent_stalled", role: "ready")))
        XCTAssertNil(TaskAttention.reason(of: task("a", reason: "agent_stalled", completed: true)))
        // A reason a newer server added is ignored, not mislabelled.
        XCTAssertNil(TaskAttention.reason(of: task("a", reason: "something_newer")))
        XCTAssertNil(TaskAttention.reason(of: task("a")))
    }

    func testEscalatedCardsComeFirstNewestFirstAndTheRestKeepTheirOrder() {
        let cards = [
            task("a"),
            task("b", reason: "agent_stalled", at: escalatedAt),
            task("c"),
            task("d", reason: "agent_wake_capped", at: escalatedAt.addingTimeInterval(600)),
        ]
        XCTAssertEqual(TaskAttention.floatFirst(cards).map(\.id), ["d", "b", "a", "c"])
        XCTAssertEqual(TaskAttention.floatFirst([cards[0], cards[2]]).map(\.id), ["a", "c"])
    }

    func testTheCardLineNamesTheReasonAndIsAbsentWithoutOne() {
        let now = escalatedAt.addingTimeInterval(3 * 3600)
        let line = TaskAttention.line(for: task("a", reason: "agent_stalled", at: escalatedAt), now: now)
        let copy = NSLocalizedString("board.card.attention_agent_stalled", comment: "")
        XCTAssertNotEqual(copy, "board.card.attention_agent_stalled", "the key must be localized")
        XCTAssertEqual(line?.hasPrefix(copy.components(separatedBy: " · %@")[0]), true)
        XCTAssertEqual(line?.contains("%@"), false)

        // No timestamp: the reason alone, with no dangling separator.
        let bare = TaskAttention.line(for: task("a", reason: "agent_stalled"), now: now)
        XCTAssertEqual(bare, copy.replacingOccurrences(of: " · %@", with: ""))

        XCTAssertNil(TaskAttention.line(for: task("a"), now: now))
    }

    func testATaskNobodyEscalatedCarriesNoAttention() {
        XCTAssertNil(task("a").attentionReason)
        XCTAssertNil(task("a").attentionAt)
        XCTAssertNil(TaskAttention.reason(of: task("a")))
    }
}
