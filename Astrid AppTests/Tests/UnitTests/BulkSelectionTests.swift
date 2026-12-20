import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-706: bulk edit by extending the selection. The Apple helper hands astrid-core what is on
/// screen and what each task allows; these pin what it hands over and how it words the answer.
final class BulkSelectionTests: XCTestCase {
    private let owner = "owner-1"
    private lazy var list = TestHelpers.createTestList(id: "L", privacy: .PRIVATE, ownerId: owner)

    func testADEV706_aTaskInAListYouMayNotEditIsSkipped_andTheNoticeSaysWhy() {
        let a = TestHelpers.createTestTask(id: "a", creatorId: owner, listIds: ["L"])
        let b = TestHelpers.createTestTask(id: "b", creatorId: owner, listIds: ["L"])
        let mine = TestHelpers.createTestTask(id: "c", creatorId: "me", listIds: nil)

        let answer = BulkSelection.reachable([a, b, mine], action: .setPriority, lists: [list], userId: "me")
        XCTAssertEqual(answer.tasks.map(\.id), ["c"], "only the task with no list the person may not edit")
        XCTAssertEqual(answer.notice, String(format: NSLocalizedString("selection.skipped.other", comment: ""),
                                             2, NSLocalizedString("selection.skip_reason.cannot_edit", comment: "")))
    }

    func testADEV706_theOwnerReachesEveryTask_withNoNotice() {
        let a = TestHelpers.createTestTask(id: "a", creatorId: owner, listIds: ["L"])
        let b = TestHelpers.createTestTask(id: "b", creatorId: owner, listIds: ["L"])
        let answer = BulkSelection.reachable([a, b], action: .complete, lists: [list], userId: owner)
        XCTAssertEqual(answer.tasks.map(\.id), ["a", "b"])
        XCTAssertNil(answer.notice)
    }

    func testADEV706_oneTaskIsNeverPlanned_soASingleEditIsUnchanged() {
        let a = TestHelpers.createTestTask(id: "a", creatorId: owner, listIds: ["L"])
        let answer = BulkSelection.reachable([a], action: .delete, lists: [list], userId: "me")
        XCTAssertEqual(answer.tasks.map(\.id), ["a"])
        XCTAssertNil(answer.notice)
    }

    /// ADEV-1025 (D80): the list's swipe-to-delete offered Delete on every row. It is offered only
    /// where core's `selection::plan(Delete, [row])` applies it — the viewer may edit the task.
    func testADEV1025_swipeDeleteIsOfferedOnlyWhereCoreDeletePlanAppliesIt() {
        let theirs = TestHelpers.createTestTask(id: "a", creatorId: owner, listIds: ["L"])
        let mine = TestHelpers.createTestTask(id: "c", creatorId: "me", listIds: nil)

        XCTAssertFalse(BulkSelection.offersDelete(theirs, lists: [list], userId: "me"),
                       "a task in a list the viewer may not edit offers no Delete")
        XCTAssertTrue(BulkSelection.offersDelete(theirs, lists: [list], userId: owner),
                      "the list's owner may delete it")
        XCTAssertTrue(BulkSelection.offersDelete(mine, lists: [list], userId: "me"))
    }

    func testADEV706_aListThisDeviceDoesNotHoldReadsAsEditable() {
        let t = TestHelpers.createTestTask(id: "a", listIds: ["unknown"])
        XCTAssertTrue(BulkSelection.target(t, id: "a", lists: [list], userId: "me").canEdit)
        XCTAssertFalse(BulkSelection.target(nil, id: "gone", lists: [], userId: "me").found)
    }

    func testADEV706_aFutureDateIsAWaitCondition() {
        let now = Date()
        let dated = TestHelpers.createTestTask(id: "a", dueDateTime: now.addingTimeInterval(3600))
        let past = TestHelpers.createTestTask(id: "b", dueDateTime: now.addingTimeInterval(-3600))
        XCTAssertTrue(BulkSelection.target(dated, id: "a", lists: [], userId: nil, now: now).hasWaitCondition)
        XCTAssertFalse(BulkSelection.target(past, id: "b", lists: [], userId: nil, now: now).hasWaitCondition)
    }

    func testADEV706_deleteAsksOnce_withTheCount_onlyForSeveral() {
        XCTAssertNil(BulkSelection.deleteConfirmation(count: 1))
        let copy = BulkSelection.deleteConfirmation(count: 3)
        XCTAssertEqual(copy?.title, String(format: NSLocalizedString("selection.delete.title", comment: ""), 3))
        XCTAssertNotEqual(copy?.title, "selection.delete.title", "the key must resolve")
    }

    func testADEV706_shiftClickAfterSomethingElseReplacedTheSelection_startsFromIt() {
        // The view set the selection directly (the palette, a sidebar switch): the stale ends are
        // ignored and the Shift range starts from the one task now selected.
        let stale = TaskSelection(ids: ["x"], anchor: "x", focus: "x")
        let next = BulkSelection.step(current: ["b"], ends: stale, .extend(id: "d"), displayed: ["a", "b", "c", "d"])
        XCTAssertEqual(next.ids, ["b", "c", "d"])
    }
}
