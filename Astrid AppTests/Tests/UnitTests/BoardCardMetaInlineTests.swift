//  BoardCardMetaInlineTests.swift
//  ADEV-743 / ADEV-744 (Jon, 2026-12-09): a card's status notes live on its one meta row, with the
//  task id, never on lines of their own. "In progress · 12m" drew under the card (ADEV-743, "there
//  should never be any status notes below cards!"), and a Done card's "✓ on Dec 9" sat on its own
//  line above the id (ADEV-744, "should be in-line if there is room"). The row wraps only when the
//  items do not fit (ADEV-690's FlowLayout).

import XCTest
@testable import Astrid_App

final class BoardCardMetaInlineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_040_000)

    private func card(_ id: String = "ADEV-1", role: String? = nil, completed: Bool = false) -> Task {
        var task = Task(id: "t", title: "t", completed: completed)
        task.identifier = id
        task.statusRole = role
        return task
    }

    func testADEV743_aDoingCardsInProgressNoteIsOnTheMetaRowAfterTheId() throws {
        var doing = card(role: "doing")
        doing.working = TaskWorking(agentName: "Claude Agent", since: now.addingTimeInterval(-12 * 60), live: true,
                                    commentId: "c1")
        doing.dueDateTime = now
        let line = try XCTUnwrap(TaskWorkingLine.line(for: doing, now: now))
        XCTAssertEqual(BoardCardMeta.items(for: doing, now: now), [.identifier("ADEV-1"), .working(line), .due])
    }

    func testADEV743_anEscalatedCardsNoteIsOnTheMetaRowToo() throws {
        var stalled = card()
        stalled.attentionReason = "agent_stalled"
        stalled.attentionAt = now.addingTimeInterval(-3_600)
        let note = try XCTUnwrap(TaskAttention.line(for: stalled, now: now))
        XCTAssertEqual(BoardCardMeta.items(for: stalled, now: now), [.identifier("ADEV-1"), .attention(note)])
    }

    func testADEV744_aDoneCardsCompletedPillSharesTheRowWithTheId() {
        var done = card(role: "done", completed: true)
        done.completedAt = now
        let text = CompletedOnLabel.text(for: done, now: now)!
        XCTAssertEqual(BoardCardMeta.items(for: done, now: now), [.identifier("ADEV-1"), .completedOn(text)])
    }

    func testADEV744_noNoteMeansTheRowIsAsBefore() {
        XCTAssertEqual(BoardCardMeta.items(for: card(), now: now), [.identifier("ADEV-1")])
    }
}
