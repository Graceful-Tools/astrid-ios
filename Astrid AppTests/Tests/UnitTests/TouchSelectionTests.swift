import AstridCore
import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-750, ADEV-1327: selecting several tasks by touch on iPhone/iPad. A long press selects;
/// while anything is selected a tap adds or removes a task, and with nothing selected a tap opens
/// the task as it always did. The bar that replaces quick add acts on the whole selection.
final class TouchSelectionTests: XCTestCase {
    private let shown = ["a", "b", "c", "d"]

    func testADEV750_withNothingSelected_aTapOpensTheTask() {
        let s = TouchSelection()
        XCTAssertEqual(s.tap("b", displayed: shown), .open)
        XCTAssertTrue(s.ids.isEmpty)
        XCTAssertFalse(s.isActive)
    }

    func testADEV750_aLongPressSelects_thenTapsAddAndRemove_untilEmpty() {
        let s = TouchSelection()
        s.select("b", displayed: shown)
        XCTAssertEqual(s.ids, ["b"])
        XCTAssertTrue(s.isActive)
        s.select("b", displayed: shown)
        XCTAssertEqual(s.ids, ["b"], "pressing a selected row again keeps it")

        XCTAssertEqual(s.tap("d", displayed: shown), .toggled)
        XCTAssertEqual(s.ids, ["b", "d"])
        XCTAssertEqual(s.tap("b", displayed: shown), .toggled)
        XCTAssertEqual(s.ids, ["d"])
        XCTAssertEqual(s.tap("d", displayed: shown), .toggled)
        XCTAssertTrue(s.ids.isEmpty, "the last tap empties it")
        XCTAssertEqual(s.tap("a", displayed: shown), .open, "and taps open tasks again")
    }

    func testADEV750_deselectAllEmptiesIt() {
        let s = TouchSelection()
        s.select("a", displayed: shown)
        _ = s.tap("c", displayed: shown)
        s.clear()
        XCTAssertTrue(s.ids.isEmpty)
    }

    func testADEV750_tasksThatLeaveTheListLeaveTheSelection() {
        let s = TouchSelection()
        s.select("a", displayed: shown)
        _ = s.tap("c", displayed: shown)
        s.prune(displayed: ["c", "d"])
        XCTAssertEqual(s.ids, ["c"])
    }

    func testADEV1327_aRowPickedUpAndDraggedIsNotLeftSelected_butASelectionOfSeveralIs() {
        let s = TouchSelection()
        s.select("a", displayed: shown)
        s.dropped("a")
        XCTAssertFalse(s.isActive)

        s.select("a", displayed: shown)
        _ = s.tap("b", displayed: shown)
        s.dropped("a")
        XCTAssertEqual(s.ids, ["a", "b"])
    }

    func testADEV1327_deleteAlwaysWaitsForConfirmation_oneTaskIncluded() {
        let rows = shown.map { TestHelpers.createTestTask(id: $0) }
        let s = TouchSelection()
        s.select("c", displayed: shown)
        s.askToDelete(rows: rows)
        XCTAssertEqual(s.pendingDelete.map(\.id), ["c"])
        XCTAssertEqual(s.ids, ["c"], "nothing is deleted or deselected yet")

        _ = s.tap("a", displayed: shown)
        s.askToDelete(rows: rows)
        XCTAssertEqual(s.pendingDelete.map(\.id), ["a", "c"], "in the order shown")
        XCTAssertFalse(TouchSelection.deleteTitle(count: 1).contains("tasks.delete"))
        XCTAssertTrue(TouchSelection.deleteTitle(count: 2).contains("2"))
        XCTAssertTrue(TouchSelection.countLabel(3).contains("3"))
    }

    /// ADEV-1646: the alert dismisses twice, and SwiftUI answers the second one's read with the
    /// selection as it was last drawn: still two tasks, 80 ms after they were deleted. Writing that
    /// back left "2 selected" up with nothing selected.
    func testADEV1646_aLateDismissalDoesNotBringTheSelectionBack() {
        var stored = TouchSelection()
        stored.select("a", displayed: shown)
        _ = stored.tap("b", displayed: shown)
        stored.askToDelete(rows: shown.map { TestHelpers.createTestTask(id: $0) })
        let drawn = stored
        let late = Binding(get: { drawn }, set: { stored = $0 })

        stored.clear()  // what confirming does once the tasks are on their way
        late.wrappedValue.pendingDelete = []
        XCTAssertFalse(stored.isActive, "selected again: \(stored.ids)")
        XCTAssertTrue(stored.pendingDelete.isEmpty)
    }

    // MARK: one wiring for lists, projects and boards (ADEV-1439)

    func testADEV1439_aTaskShownTwiceCountsOnce_andTheBarGetsTheCachedTask() {
        // A project's row carries its chips as its lists; sorted by List a task can be in two sections.
        let drawn = ["b", "a", "b", "c"].map { TestHelpers.createTestTask(id: $0, listIds: []) }
        let held = ["a", "b"].map { TestHelpers.createTestTask(id: $0, priority: .high, listIds: ["l1", "l2"]) }
        let rows = TouchSelection.rows(shown: drawn, held: Dictionary(uniqueKeysWithValues: held.map { ($0.id, $0) }))
        XCTAssertEqual(rows.map(\.id), ["b", "a", "c"], "in the order first shown")
        XCTAssertEqual(rows[0].listIds, ["l1", "l2"], "the cached task, not the copy drawn")
        XCTAssertEqual(rows[1].priority, .high)
        XCTAssertEqual(rows[2].listIds, [], "a task the cache does not hold is still there")
    }

    func testADEV1439_aScopeReadsAndWritesTheSurfacesOwnSelection() {
        let stored = TouchSelection()
        let drawn = ["a", "b", "a"].map { TestHelpers.createTestTask(id: $0) }
        let scope = TouchSelectionScope(stored, shown: drawn, held: [:])
        XCTAssertEqual(scope.displayed, ["a", "b"])
        XCTAssertFalse(scope.isActive)
        scope.selection.select("a", displayed: scope.displayed)
        XCTAssertEqual(stored.ids, ["a"])
        XCTAssertTrue(scope.isActive && scope.contains("a") && !scope.contains("b"))
    }

    func testADEV1439_aCardOutsideDonesWindowIsNotSelectable() {
        let now = Date()
        var recent = TestHelpers.createTestTask(id: "new"), old = TestHelpers.createTestTask(id: "old")
        recent.completed = true; recent.completedAt = now
        old.completed = true; old.completedAt = Calendar.current.date(byAdding: .day, value: -90, to: now)
        let done = ProjectBoardColumn(id: "done", name: "Done", description: "", kind: .done)
        let ready = ProjectBoardColumn(id: "ready", name: "Ready", description: "", kind: .status)
        XCTAssertEqual(BoardColumnView.kept([recent, old], in: done, since: .thisWeek).map(\.id), ["new"])
        XCTAssertEqual(BoardColumnView.kept([recent, old], in: ready, since: .thisWeek).map(\.id), ["new", "old"])
    }

    @MainActor
    func testADEV1439_theStandInTasksAreForUITestsOnly() {
        let on = ["-uiTesting", "-uiTestProjectBoard", "-uiTestProjectTasks", "list"]
        XCTAssertEqual(UITestProjectTasks.viewMode(arguments: on), "list")
        XCTAssertNil(UITestProjectTasks.viewMode(arguments: Array(on.dropFirst())))
        XCTAssertNil(UITestProjectTasks.viewMode(arguments: ["-uiTesting", "-uiTestProjectTasks", "list"]))
        XCTAssertNil(UITestProjectTasks.viewMode(arguments: ["-uiTesting", "-uiTestProjectBoard", "-uiTestProjectTasks"]))
        let list = TaskList(id: "l", name: UITestProjectTasks.listName)
        XCTAssertNil(UITestProjectTasks.placed([list]).first?.projectId, "no other run's list moves")
    }

    // MARK: the quick set's rules

    func testADEV1327_theQuickSetShowsWhatEveryTaskShares() {
        let due = Date(timeIntervalSince1970: 1_798_329_600)
        let a = TestHelpers.createTestTask(id: "a", priority: .high, dueDateTime: due, assigneeId: "u1", listIds: ["x", "y"])
        let b = TestHelpers.createTestTask(id: "b", priority: .high, dueDateTime: due, assigneeId: "u2", listIds: ["y", "z"])
        let common = BulkQuickSet([a, b])
        XCTAssertEqual(common.priority, .high)
        XCTAssertEqual(common.due, due)
        XCTAssertFalse(common.dueDiffers)
        XCTAssertNil(common.assigneeId)
        XCTAssertTrue(common.assigneeDiffers)
        XCTAssertEqual(common.listIds, ["y"])
    }

    func testADEV1327_differentValuesReadAsMixed_andNoValueIsNotMixed() {
        let a = TestHelpers.createTestTask(id: "a", priority: .low, dueDateTime: Date())
        let b = TestHelpers.createTestTask(id: "b", priority: .high)
        let common = BulkQuickSet([a, b])
        XCTAssertNil(common.priority)
        XCTAssertTrue(common.dueDiffers)
        XCTAssertFalse(common.assigneeDiffers, "nobody holds either")
    }

    func testADEV1327_changingTheSharedListsKeepsTheOnesOnlySomeTasksAreOn() {
        XCTAssertEqual(BulkQuickSet.listIds(of: ["x", "y"], shared: ["y"], chosen: ["z"]), ["x", "z"])
        XCTAssertEqual(BulkQuickSet.listIds(of: ["y", "z"], shared: ["y"], chosen: ["z"]), ["z"])
        XCTAssertEqual(BulkQuickSet.listIds(of: ["x", "y"], shared: ["y"], chosen: ["y"]), ["x", "y"])
    }

    func testADEV1327_projectStateIsOfferedOnlyForTasksOfOneProject() {
        var one = TaskList(id: "l1", name: "One"); one.projectId = "p1"
        var two = TaskList(id: "l2", name: "Two"); two.projectId = "p1"
        var other = TaskList(id: "l3", name: "Other"); other.projectId = "p2"
        let lists = [one, two, other]
        let a = TestHelpers.createTestTask(id: "a", listIds: ["l1"])
        let b = TestHelpers.createTestTask(id: "b", listIds: ["l2"])
        let c = TestHelpers.createTestTask(id: "c", listIds: ["l3"])
        XCTAssertEqual(BulkQuickSet.sharedProjectId([a, b], lists: lists), "p1")
        XCTAssertNil(BulkQuickSet.sharedProjectId([a, c], lists: lists))
        XCTAssertNil(BulkQuickSet.sharedProjectId([a, TestHelpers.createTestTask(id: "d")], lists: lists))
    }

    @MainActor
    func testADEV1327_onePriorityReachesEveryTask_andATimedTaskKeepsItsTime() {
        let rows = ["adev1327-a", "adev1327-b"].map { TestHelpers.createTestTask(id: $0) }
        rows.forEach(TaskService.shared.adoptForTesting)
        TouchSelection.setPriority(.high, on: rows)
        for id in rows.map(\.id) {
            XCTAssertEqual(TaskService.shared.tasks.first { $0.id == id }?.priority, .high, id)
        }

        let nine = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
        let day = Calendar.current.date(byAdding: .day, value: 3, to: Date())!
        let moved = DueEditor.choose(.day(day), date: nine, isAllDay: false)
        XCTAssertEqual(moved?.date.map { Calendar.current.component(.hour, from: $0) }, 9)
        XCTAssertEqual(moved?.isAllDay, false)
    }
}
