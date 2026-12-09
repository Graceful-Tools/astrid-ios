import AstridCore
import XCTest

/// ADEV-706 (core ADEV-696): bulk edit extends the selection. The gestures and the skip rule are
/// astrid-core's `selection` and `selectionPlan`; these pin the Swift face of both doors.
final class SelectionRulesTests: XCTestCase {
    private let shown = ["a", "b", "c", "d"]

    func testADEV706_shiftClickTakesTheRangeFromTheAnchor_inDisplayedOrder() throws {
        let one = try CoreRules.selection(TaskSelection(), .click(id: "b"), displayed: shown)
        XCTAssertEqual(one, TaskSelection(ids: ["b"], anchor: "b", focus: "b"))
        let range = try CoreRules.selection(one, .extend(id: "d"), displayed: shown)
        XCTAssertEqual(range.ids, ["b", "c", "d"])
        XCTAssertEqual(range.anchor, "b")
        XCTAssertEqual(range.focus, "d", "the detail pane follows the task last selected")
    }

    func testADEV706_shiftArrowSteps_cmdClickToggles_escapeReturnsToOne() throws {
        let one = TaskSelection(ids: ["b"], anchor: "b", focus: "b")
        let stepped = try CoreRules.selection(one, .step(.up), displayed: shown)
        XCTAssertEqual(stepped.ids, ["a", "b"])
        let toggled = try CoreRules.selection(stepped, .toggle(id: "d"), displayed: shown)
        XCTAssertEqual(Set(toggled.ids), ["a", "b", "d"])
        let cleared = try CoreRules.selection(toggled, .clear, displayed: shown)
        XCTAssertEqual(cleared.ids, ["d"])
    }

    func testADEV706_refreshDropsWhatLeftTheView() throws {
        let three = TaskSelection(ids: ["a", "b", "c"], anchor: "a", focus: "c")
        let after = try CoreRules.selection(three, .refresh, displayed: ["a", "b"])
        XCTAssertEqual(after.ids, ["a", "b"])
        XCTAssertEqual(after.focus, "b")
    }

    func testADEV706_thePlanSkipsWhatCannotBeEdited_andCountsWhy() throws {
        let plan = try CoreRules.selectionPlan(.moveToColumn(waiting: true, namesCondition: false), targets: [
            SelectionTarget(id: "a", hasWaitCondition: true),
            SelectionTarget(id: "b", canEdit: false),
            SelectionTarget(id: "c"),
        ])
        XCTAssertEqual(plan.applied, ["a"])
        XCTAssertEqual(plan.skipped.map(\.id), ["b", "c"])
        XCTAssertEqual(plan.notice?.skipped, 2)
        XCTAssertEqual(Set(plan.notice?.reasons.map(\.reason) ?? []), [.cannotEdit, .needsWaitCondition])
    }

    func testADEV706_nothingSkippedMeansNoNotice() throws {
        let plan = try CoreRules.selectionPlan(.setPriority, targets: [SelectionTarget(id: "a")])
        XCTAssertEqual(plan.applied, ["a"])
        XCTAssertNil(plan.notice)
    }
}
