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
        // Moved on without the server's clear reaching this copy: nothing is drawn. Ready is a lane
        // that asks for a person (ADEV-671, core ADEV-648); Doing and Waiting are not.
        XCTAssertNil(TaskAttention.reason(of: task("a", reason: "agent_stalled", role: "doing")))
        XCTAssertNil(TaskAttention.reason(of: task("a", reason: "agent_stalled", role: "waiting")))
        XCTAssertEqual(TaskAttention.reason(of: task("a", reason: "agent_stalled", role: "ready")), .agentStalled)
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

    /// ADEV-516: an agent's hand-back to a person (`agent_question`, web ADEV-505) is recognised
    /// and floats first like the others. (How the card draws it is ADEV-538, below.)
    @MainActor
    func testADEV516_anAgentsQuestionIsRecognisedAndFloatsFirst() throws {
        let question = task("q", reason: "agent_question", at: escalatedAt)
        XCTAssertEqual(TaskAttention.reason(of: question), .agentQuestion)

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

    /// ADEV-538: a question is a short "New question" badge on the card itself, not a sentence
    /// under it naming who asked and for whom (the assignee says who it is for; the comments say
    /// who asked). Escalations keep their line; a card with no question has no badge.
    func testADEV538_aQuestionIsABadgeOnTheCardNotALineUnderIt() {
        let now = escalatedAt.addingTimeInterval(3600)
        let question = task("q", reason: "agent_question", at: escalatedAt)

        let badge = NSLocalizedString("board.card.new_question", comment: "")
        XCTAssertEqual(badge, "New question")
        XCTAssertEqual(TaskAttention.badge(for: question), badge)
        XCTAssertNil(TaskAttention.line(for: question, now: now), "no line under the card for a question")

        // Escalations are unchanged: a line, no badge.
        let stalled = task("s", reason: "agent_stalled", at: escalatedAt)
        XCTAssertNotNil(TaskAttention.line(for: stalled, now: now))
        XCTAssertNil(TaskAttention.badge(for: stalled))

        // No question, or a question already answered and moved on: nothing.
        XCTAssertNil(TaskAttention.badge(for: task("a")))
        XCTAssertNil(TaskAttention.badge(for: task("q", reason: "agent_question", role: "doing")))
        XCTAssertNil(TaskAttention.badge(for: task("q", reason: "agent_question", completed: true)))
    }

    /// ADEV-671 (core ADEV-648, web ADEV-647): an agent's handover in Ready asks for a person
    /// too. The card's assignee reads "Waiting on you · {age}"; everyone else still reads
    /// "New question". Contract: astrid-core contracts/fixtures/task-attention.json,
    /// `attention/a-ready-card-handed-to-a-person`.
    func testADEV671_aReadyHandoverSaysWaitingOnYouToItsAssignee() {
        let now = escalatedAt.addingTimeInterval(3 * 3600)
        var handover = task("q", reason: "agent_question", at: escalatedAt, role: "ready")
        handover.assigneeId = "jon"

        XCTAssertEqual(TaskAttention.reason(of: handover), .agentQuestion, "Ready asks for a person now")
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        let age = formatter.localizedString(for: escalatedAt, relativeTo: now)
        XCTAssertEqual(TaskAttention.badge(for: handover, viewerId: "jon", now: now), "Waiting on you · \(age)")
        XCTAssertEqual(TaskAttention.badge(for: handover, viewerId: "someone-else", now: now), "New question")
        XCTAssertEqual(TaskAttention.badge(for: handover, viewerId: nil, now: now), "New question")

        // A co-assignee is waited on too (AssigneeResolver, AITD-466).
        handover.assigneeIds = ["jon", "ana"]
        XCTAssertEqual(TaskAttention.badge(for: handover, viewerId: "ana", now: now), "Waiting on you · \(age)")

        // No time recorded: the age is dropped, not shown empty.
        var untimed = task("u", reason: "agent_question", role: "ready")
        untimed.assigneeId = "jon"
        XCTAssertEqual(TaskAttention.badge(for: untimed, viewerId: "jon", now: now), "Waiting on you")

        // The Inbox question reads the same way for its assignee (web shows it in either lane).
        var inbox = task("i", reason: "agent_question", at: escalatedAt)
        inbox.assigneeId = "jon"
        XCTAssertEqual(TaskAttention.badge(for: inbox, viewerId: "jon", now: now), "Waiting on you · \(age)")

        // The bottom row carries the same text.
        XCTAssertEqual(BoardCardMeta.items(for: handover, viewerId: "jon", now: now), [.question("Waiting on you · \(age)")])
    }

    /// ADEV-671: the pinned core floats a Ready handover above the rest of Ready (core ADEV-648),
    /// the way it floats the Inbox's.
    @MainActor
    func testADEV671_theCoreFloatsAReadyHandoverFirst() throws {
        let cards = [
            task("a", role: "ready"),
            task("b", reason: "agent_question", at: escalatedAt, role: "ready"),
        ].map { card -> Task in
            var filed = card
            filed.listIds = ["board"]
            return filed
        }
        var list = TaskList(id: "board", name: "Board")
        list.projectId = "p1"
        list.manualSortOrder = ["a", "b"]
        let session = try CoreBoardFixture.session(tasks: cards, lists: [list],
                                                   projects: [Project(id: "p1", name: "Board")])
        let columns = try CoreBoardFixture.drawn(session, listId: "board")
        XCTAssertEqual(columns.first { $0.id == "ready" }?.ids, ["b", "a"])
    }

    /// ADEV-550: the pill sits in the card's bottom row, right after the task id and before the
    /// date, not at the top of the card. iOS and Mac both draw this order.
    @MainActor
    func testADEV550_theQuestionPillSitsAfterTheTaskIdInTheBottomRow() {
        let pill = NSLocalizedString("board.card.new_question", comment: "")
        var question = task("q", reason: "agent_question", at: escalatedAt)
        question.identifier = "ADEV-550"
        question.dueDateTime = escalatedAt
        XCTAssertEqual(BoardCardMeta.items(for: question), [.identifier("ADEV-550"), .question(pill), .due])
        XCTAssertEqual(BoardCardMeta.items(for: question, showsDue: false), [.identifier("ADEV-550"), .question(pill)])

        // No id: the pill leads the row, so the row still shows.
        XCTAssertEqual(BoardCardMeta.items(for: task("q", reason: "agent_question", at: escalatedAt)), [.question(pill)])

        // No question: the row is the id and date as before.
        var plain = task("a")
        plain.identifier = "ADEV-1"
        XCTAssertEqual(BoardCardMeta.items(for: plain), [.identifier("ADEV-1")])
    }

    /// ADEV-550 (Jon's follow-up): the pill stands out — a solid red capsule with white text, not
    /// the tinted wash every other pill uses. `Theme.error` is the same red in every theme and
    /// `Theme.textInverted` is white on both platforms, so it reads the same on light, dark and Ocean.
    @MainActor
    func testADEV550_theQuestionPillIsSolidRedWithWhiteText() {
        XCTAssertEqual(BoardQuestionBadge.style, .solid(fill: Theme.error, text: Theme.onErrorFill))
        XCTAssertEqual(Theme.onErrorFill, AstridTokens.light.textInverted, "white text on the red")
        XCTAssertEqual(AstridTokens.light.error, AstridTokens.dark.error, "the red must not change with the theme")
        XCTAssertEqual(AstridTokens.light.error, AstridTokens.ocean.error, "the red must not change with the theme")
    }

    func testATaskNobodyEscalatedCarriesNoAttention() {
        XCTAssertNil(task("a").attentionReason)
        XCTAssertNil(task("a").attentionAt)
        XCTAssertNil(TaskAttention.reason(of: task("a")))
    }
}
