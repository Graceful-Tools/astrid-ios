import XCTest
@testable import Astrid_Mac

/// ADEV-764 (follow-up to ADEV-751; spec astrid-web `docs/specs/PROJECT_VIEW.md`): on the Mac a
/// project opens as it always has, a board sorted by List (its lanes), and offers list view and the
/// other sorts through the same list/board switch and sort a list has. The choice is the person's,
/// kept on the server with the rest of their project view (ADEV-766).
final class MacProjectViewPlanTests: XCTestCase {
    /// ADEV-764: nothing chosen yet, a wide screen opens the board sorted by List.
    func testNothingChosenOpensTheLanes_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: nil, savedSort: nil), .lanes)
    }

    /// ADEV-764: list view keeps the chosen sort; with none chosen it is sorted by List, the wide
    /// default, so it shows a section per list.
    func testListViewKeepsTheChosenSort_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "list", savedSort: "priority"), .list(sortBy: "priority"))
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "list", savedSort: "auto"), .list(sortBy: "auto"))
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "list", savedSort: nil), .list(sortBy: ProjectViewRule.listSort))
    }

    /// ADEV-764: board view is the lanes. A flat board for the other sorts is its own follow-up, so
    /// a saved sort does not change the board yet.
    func testBoardViewIsTheLanes_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "board", savedSort: nil), .lanes)
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "board", savedSort: "priority"), .lanes)
    }

    /// ADEV-764: the sort the menu shows is the saved one, or List when none is saved.
    func testTheMenuShowsTheSavedSortOrList_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.menuSort(savedSort: nil), ProjectViewRule.listSort)
        XCTAssertEqual(MacProjectViewPlan.menuSort(savedSort: "when"), "when")
    }
}
