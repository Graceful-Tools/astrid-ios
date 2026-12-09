//  TaskWorkingTests.swift
//  ADEV-723: a Doing card says "In progress · 14m" while an agent's session is live, "Waiting to
//  land · 14m" once it is not, and a tap opens the task at the pickup comment. The server serves
//  `working` on open Doing tasks held by an agent (web ADEV-733, `lib/tasks/v1-task-working.ts`).

import XCTest
@testable import Astrid_App

final class TaskWorkingTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_796_040_000)

    /// The exact shape web serves (ADEV-733).
    private let served = #"{"id":"t1","title":"x","description":"","priority":0,"isPrivate":false,"completed":false,"isAllDay":false,"statusRole":"doing","working":{"agentName":"Claude Agent","device":"Mac","session":"pid 19944","sessionUrl":null,"since":"2026-12-09T06:30:44.985Z","live":true,"heartbeatAt":"2026-12-09T06:30:44.960Z","commentId":"cmxfr1m9i"}}"#

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: raw) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: raw) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: raw))
            }
            return date
        }
        return decoder
    }

    private func doing(live: Bool = true, since: Date? = nil, commentId: String? = "c1",
                       role: String? = "doing", completed: Bool = false) -> Task {
        var task = Task(id: "t", title: "t", completed: completed)
        task.statusRole = role
        task.working = TaskWorking(agentName: "Claude Agent", since: since ?? self.since, live: live,
                                   commentId: commentId)
        return task
    }

    // MARK: - Decoding

    func testADEV723_theServedWorkingDecodesAndSurvivesAReencode() throws {
        let task = try decoder().decode(Task.self, from: Data(served.utf8))
        XCTAssertEqual(task.working?.agentName, "Claude Agent")
        XCTAssertEqual(task.working?.live, true)
        XCTAssertEqual(task.working?.commentId, "cmxfr1m9i")
        XCTAssertNotNil(task.working?.since)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let again = try decoder().decode(Task.self, from: encoder.encode(task))
        XCTAssertEqual(again.working?.commentId, "cmxfr1m9i")
        XCTAssertEqual(again.working?.live, true)
    }

    /// A `working` this build cannot read never costs the task (one bad field once failed a whole
    /// tasks array, `Task.Priority`).
    func testADEV723_anUnreadableWorkingNeverFailsTheTask() throws {
        let json = #"{"id":"t1","title":"x","description":"","priority":0,"isPrivate":false,"completed":false,"isAllDay":false,"working":"yes"}"#
        let task = try decoder().decode(Task.self, from: Data(json.utf8))
        XCTAssertEqual(task.title, "x")
        XCTAssertNil(TaskWorkingLine.line(for: task))
    }

    /// The pinned core takes a task carrying the served `working` into its cache and draws it in
    /// Doing. Before the core fix in ADEV-723, core read `working.agent` as required and refused
    /// the whole task.
    @MainActor
    func testADEV723_thePinnedCoreKeepsATaskCarryingTheServedWorking() throws {
        var task = try decoder().decode(Task.self, from: Data(served.utf8))
        task.listIds = ["board"]
        var list = TaskList(id: "board", name: "Board")
        list.projectId = "p1"
        let session = try CoreBoardFixture.session(tasks: [task], lists: [list],
                                                   projects: [Project(id: "p1", name: "Board")])
        let columns = try CoreBoardFixture.drawn(session, listId: "board")
        XCTAssertEqual(columns.first { $0.id == "doing" }?.ids, ["t1"])
    }

    // MARK: - The line

    func testADEV723_aLiveClaimSaysInProgressWithItsAge() throws {
        let now = since.addingTimeInterval(14 * 60 + 20)
        let line = try XCTUnwrap(TaskWorkingLine.line(for: doing(), now: now))
        let copy = NSLocalizedString("board.card.working_in_progress", comment: "")
        XCTAssertNotEqual(copy, "board.card.working_in_progress", "the key must be localized")
        XCTAssertEqual(line.text, String(format: copy, TaskWorkingLine.age(since: since, now: now)))
        XCTAssertTrue(line.live)
        XCTAssertEqual(line.commentId, "c1")
        XCTAssertFalse(line.text.contains("Claude"), "no agent on the row")
        XCTAssertFalse(line.text.contains("Mac"), "no device on the row")
    }

    /// A lapsed claim (the server says not live) never shows "In progress".
    func testADEV723_aLapsedClaimSaysWaitingToLandNeverInProgress() throws {
        let now = since.addingTimeInterval(3 * 3600)
        let line = try XCTUnwrap(TaskWorkingLine.line(for: doing(live: false), now: now))
        let inProgress = NSLocalizedString("board.card.working_in_progress", comment: "")
            .replacingOccurrences(of: " · %@", with: "")
        let waiting = NSLocalizedString("board.card.working_waiting_to_land", comment: "")
        XCTAssertNotEqual(waiting, "board.card.working_waiting_to_land", "the key must be localized")
        XCTAssertFalse(line.text.contains(inProgress))
        XCTAssertEqual(line.text, String(format: waiting, TaskWorkingLine.age(since: since, now: now)))
        XCTAssertFalse(line.live)
    }

    func testADEV723_onlyAnOpenDoingCardWithWorkingDrawsALine() {
        XCTAssertNil(TaskWorkingLine.line(for: doing(role: "ready")))
        XCTAssertNil(TaskWorkingLine.line(for: doing(role: nil)))
        XCTAssertNil(TaskWorkingLine.line(for: doing(completed: true)))
        XCTAssertNil(TaskWorkingLine.line(for: Task(id: "t", title: "t")))
    }

    /// The age is short, the core's way (`attention::age_label`): whole minutes, hours or days,
    /// never under a minute.
    func testADEV723_theAgeIsShortWholeUnits() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(TaskWorkingLine.age(since: since, now: since.addingTimeInterval(14 * 60 + 59), locale: en), "14m")
        XCTAssertEqual(TaskWorkingLine.age(since: since, now: since.addingTimeInterval(5 * 3600 + 3599), locale: en), "5h")
        XCTAssertEqual(TaskWorkingLine.age(since: since, now: since.addingTimeInterval(3 * 86_400 + 5), locale: en), "3d")
        XCTAssertEqual(TaskWorkingLine.age(since: since, now: since.addingTimeInterval(3), locale: en), "1m")
        XCTAssertEqual(TaskWorkingLine.age(since: since, now: since.addingTimeInterval(-500), locale: en), "1m")
    }

    // MARK: - Opening at the comment

    @MainActor
    func testADEV723_openingACardHandsItsPickupCommentToTheDetailOnce() {
        TaskCommentFocus.request(for: doing())
        XCTAssertEqual(TaskCommentFocus.take(taskId: "t"), "c1")
        XCTAssertNil(TaskCommentFocus.take(taskId: "t"), "taken once")

        // A card with no working, or no pickup comment, asks for nothing.
        TaskCommentFocus.request(for: doing(commentId: nil))
        XCTAssertNil(TaskCommentFocus.take(taskId: "t"))
        TaskCommentFocus.request(for: Task(id: "t", title: "t"))
        XCTAssertNil(TaskCommentFocus.take(taskId: "t"))
    }
}
