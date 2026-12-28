import Combine
import XCTest
import SwiftUI
@testable import Astrid_App

@MainActor
final class TaskPresenterTests: XCTestCase {

    func testShowTaskWithObject() {
        // Given: A TaskPresenter instance and a mock task
        let presenter = TaskPresenter.shared
        let mockTask = Task(
            id: "test-task-123",
            title: "Test Task",
            description: "Test Description",
            creatorId: "user-123",
            isAllDay: true,
            repeating: .never,
            priority: .medium,
            isPrivate: false,
            completed: false
        )

        // When: showTask is called with the task object
        presenter.showTask(mockTask)

        // Then: The presenter should update its state
        XCTAssertEqual(presenter.taskToShow?.id, mockTask.id, "taskToShow should be set to the provided task")
        XCTAssertTrue(presenter.isShowingTask, "isShowingTask should be true")
    }

    func testDismissClearsState() {
        // Given: A TaskPresenter with an active task
        let presenter = TaskPresenter.shared
        let mockTask = Task(
            id: "test-task-456",
            title: "Another Test Task",
            description: "",
            creatorId: "user-123",
            isAllDay: false,
            repeating: .never,
            priority: .none,
            isPrivate: false,
            completed: false
        )
        presenter.showTask(mockTask)

        // Verify initial state
        XCTAssertNotNil(presenter.taskToShow)
        XCTAssertTrue(presenter.isShowingTask)

        // When: dismiss is called
        presenter.dismiss()

        // Then: The state should be cleared
        XCTAssertNil(presenter.taskToShow, "taskToShow should be nil after dismiss")
        XCTAssertFalse(presenter.isShowingTask, "isShowingTask should be false after dismiss")
    }

    /// ADEV-1407: the main view leaves Settings when a task is pushed. It hears of each push once;
    /// subscribing again while a task still shows says nothing, or Settings would close itself.
    func testADEV_1407PushIsSaidOnceAndNeverReplayed() {
        let presenter = TaskPresenter.shared
        let task = Task(id: "test-task-789", title: "Pushed", description: "", creatorId: "user-123",
                        isAllDay: false, repeating: .never, priority: .none, isPrivate: false, completed: false)
        presenter.showTask(task)
        defer { presenter.dismiss() }

        var heard = 0
        let subscription = presenter.pushed.sink { heard += 1 }
        defer { subscription.cancel() }
        XCTAssertEqual(heard, 0, "an earlier push must not be replayed")

        presenter.showTask(task)
        XCTAssertEqual(heard, 1)
    }
}
