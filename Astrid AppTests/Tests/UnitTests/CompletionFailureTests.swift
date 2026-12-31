//  CompletionFailureTests.swift
//  ADEV-1590: completing or reopening a task that fails says so, and the task finished last leads
//  the places that show finished work by when it was finished.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class CompletionFailureTests: XCTestCase {
    override func setUp() async throws { AppErrorCenter.shared.clear() }
    override func tearDown() async throws { AppErrorCenter.shared.clear() }

    /// A task the core does not hold: completing it is refused, for real.
    private func unknown(completed: Bool) -> Task {
        Task(id: "missing-\(UUID().uuidString)", title: "Not here", completed: completed)
    }

    private func bannerAppears(_ message: String) async throws {
        for _ in 0..<100 where AppErrorCenter.shared.current == nil {
            try await _Concurrency.Task.sleep(for: .milliseconds(20))
        }
        let text = try XCTUnwrap(AppErrorCenter.shared.current?.text, "the failure was silent")
        XCTAssertTrue(text.hasPrefix(message), text)
    }

    func testAFailedCompletionIsReported_ADEV1590() async throws {
        AppActions.toggleCompleted(unknown(completed: false))
        try await bannerAppears(NSLocalizedString("mac.failed.complete", comment: ""))
    }

    func testAFailedReopenIsReported_ADEV1590() async throws {
        AppActions.toggleCompleted(unknown(completed: true))
        try await bannerAppears(NSLocalizedString("mac.failed.save", comment: ""))
    }

    func testACompletionThatWorksSaysNothing_ADEV1590() async throws {
        let made = try await TaskService.shared.createTask(listIds: [], title: "Works \(UUID().uuidString)")
        let done = await AppActions.setCompleted(made, true)
        XCTAssertEqual(done?.completed, true)
        XCTAssertNil(AppErrorCenter.shared.current)
    }

    /// Three quick completions, in another order than the tasks were made or ranked: each leads Done
    /// and "Recently completed" at once, and stays there when the server's copy lands. The server
    /// keeps the time the phone sent and only its own `updatedAt` differs.
    func testTheTaskCompletedLastLeads_ADEV1590() throws {
        var board = TaskList(id: "board", name: "Board")
        board.projectId = "project"
        board.sortBy = "completedAt"
        board.filterCompletion = "all"
        let tasks = ["first", "second", "third"].enumerated().map { index, id in
            var task = Task(id: id, title: id)
            task.listIds = ["board"]
            task.assigneeId = "me"
            task.priority = Task.Priority(rawValue: index) ?? .none
            task.createdAt = Date().addingTimeInterval(TimeInterval(index * 60 - 600))
            return task
        }
        let session = try CoreBoardFixture.session(tasks: tasks, lists: [board],
                                                   projects: [Project(id: "project", name: "Board")])
        func done() throws -> [String] {
            try CoreBoardFixture.drawn(session, listId: "board").first { $0.id == VIRTUAL_DONE_COLUMN_ID }?.ids ?? []
        }

        var finished: [Task] = []
        for (id, expected) in [("second", ["second"]), ("third", ["third", "second"]),
                               ("first", ["first", "third", "second"])] {
            let command = CoreCommand.completeTask(
                taskId: id, completed: true, task: tasks.first { $0.id == id }, timerDuration: nil,
                lastTimerValue: nil, completedAt: nil, source: nil)
            finished.append(try CoreRowsFixture.wait(session, command, as: Task.self))
            XCTAssertEqual(try done(), expected, "right after completing \(id)")
            Thread.sleep(forTimeInterval: 0.01)
        }

        // The server answers out of order: its own `updatedAt`, the phone's `completedAt`.
        let echoed = finished.enumerated().map { index, task in
            var copy = task
            copy.updatedAt = Date().addingTimeInterval(TimeInterval(10 - index))
            return copy
        }
        var echo = CoreCommand(kind: "seedCache")
        echo.set("tasks", echoed)
        echo.set("lists", [board])
        echo.set("projects", [Project(id: "project", name: "Board")])
        struct Seeded: Decodable { let seeded: Bool }
        _ = try session.runBlocking(echo, as: Seeded.self)
        XCTAssertEqual(try done(), ["first", "third", "second"], "after the server answers")

        XCTAssertEqual(try CoreRowsFixture.rows(echoed, list: board), ["first", "third", "second"])
        var mine = MyTasksPreferences()
        mine.sortBy = "completedAt"
        mine.filterCompletion = "all"
        XCTAssertEqual(try CoreRowsFixture.myTasks(echoed, userId: "me", preferences: mine),
                       ["first", "third", "second"])
    }
}
