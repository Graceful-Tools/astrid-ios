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

    /// ADEV-507: the pinned core keeps the fields through its cache and floats escalated cards,
    /// newest first, over the list's manual order. A core pinned before they existed drops both.
    @MainActor
    func testADEV507_theCoreKeepsTheFieldsAndFloatsEscalatedCards() throws {
        let cards = [
            task("a"),
            task("b", reason: "agent_stalled", at: escalatedAt),
            task("c"),
            task("d", reason: "agent_wake_capped", at: escalatedAt.addingTimeInterval(600)),
        ].map { card -> Task in
            var filed = card
            filed.listIds = ["board"]
            return filed
        }
        var list = TaskList(id: "board", name: "Board")
        list.projectId = "p1"
        list.manualSortOrder = ["a", "b", "c", "d"]
        let session = try CoreBoardFixture.session(tasks: cards, lists: [list],
                                                   projects: [Project(id: "p1", name: "Board")])
        let columns = try CoreBoardFixture.drawn(session, listId: "board")
        XCTAssertEqual(columns.first { $0.id == VIRTUAL_INBOX_COLUMN_ID }?.ids, ["d", "b", "a", "c"])
    }

    /// ADEV-507: the server's JSON reaches the Swift model, and a re-encode keeps it.
    func testADEV507_theFieldsDecodeAndSurviveAReencode() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = #"{"id":"t1","title":"x","description":"","priority":0,"isPrivate":false,"completed":false,"isAllDay":false,"attentionReason":"agent_stalled","attentionAt":"2026-11-30T12:00:00Z"}"#
        let decoded = try decoder.decode(Task.self, from: Data(json.utf8))
        let again = try decoder.decode(Task.self, from: encoder.encode(decoded))
        XCTAssertEqual(TaskAttention.reason(of: again), .agentStalled)
        XCTAssertEqual(again.attentionAt, decoded.attentionAt)
        XCTAssertNotNil(again.attentionAt)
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

    /// ADEV-516: an agent's hand-back to a person (`agent_question`, web ADEV-505) draws its own
    /// line, "Agent has a question for you", in every language, and floats first like the others.
    @MainActor
    func testADEV516_anAgentsQuestionDrawsItsLineAndFloatsFirst() throws {
        let question = task("q", reason: "agent_question", at: escalatedAt)
        XCTAssertEqual(TaskAttention.reason(of: question), .agentQuestion)

        let copy = NSLocalizedString("board.card.attention_agent_question", comment: "")
        XCTAssertEqual(copy, "Agent has a question for you · %@")
        let line = TaskAttention.line(for: question, now: escalatedAt.addingTimeInterval(3600))
        XCTAssertEqual(line?.hasPrefix("Agent has a question for you · "), true)

        let cards = [task("a"), question].map { card -> Task in
            var filed = card
            filed.listIds = ["board"]
            return filed
        }
        var list = TaskList(id: "board", name: "Board")
        list.projectId = "p1"
        list.manualSortOrder = ["a", "q"]
        let session = try CoreBoardFixture.session(tasks: cards, lists: [list],
                                                   projects: [Project(id: "p1", name: "Board")])
        let columns = try CoreBoardFixture.drawn(session, listId: "board")
        XCTAssertEqual(columns.first { $0.id == VIRTUAL_INBOX_COLUMN_ID }?.ids, ["q", "a"])
    }

    func testATaskNobodyEscalatedCarriesNoAttention() {
        XCTAssertNil(task("a").attentionReason)
        XCTAssertNil(task("a").attentionAt)
        XCTAssertNil(TaskAttention.reason(of: task("a")))
    }
}
