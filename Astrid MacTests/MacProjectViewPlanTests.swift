import XCTest
@testable import Astrid_Mac

/// ADEV-764 (follow-up to ADEV-751; spec astrid-web `docs/specs/PROJECT_VIEW.md`): on the Mac a
/// project opens as it always has, a board sorted by List (its lanes), and offers list view and the
/// other sorts through the same list/board switch and sort a list has. The choice is the person's,
/// kept on the server with the rest of their project view (ADEV-766). Board view with a sort other
/// than List is one flat board on the project's columns (ADEV-788).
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

    /// ADEV-764: board view sorted by List, or with no sort saved, is the lanes.
    func testBoardViewByListIsTheLanes_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "board", savedSort: nil), .lanes)
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "board", savedSort: ProjectViewRule.listSort), .lanes)
    }

    /// ADEV-788: board view with any other sort is one flat board on the project's columns, as on
    /// iPhone and iPad (ADEV-751).
    func testBoardViewWithAnotherSortIsOneFlatBoard_ADEV788() {
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "board", savedSort: "priority"), .board(sortBy: "priority"))
        XCTAssertEqual(MacProjectViewPlan.plan(savedMode: "board", savedSort: "auto"), .board(sortBy: "auto"))
    }

    /// ADEV-788: the lanes and the flat board are both board view on the switch, so a sort chosen
    /// in board view keeps board view.
    func testTheLanesAndTheFlatBoardAreBothBoardView_ADEV788() {
        XCTAssertEqual(MacProjectViewPlan.lanes.viewMode, ProjectViewMode.board)
        XCTAssertEqual(MacProjectViewPlan.board(sortBy: "when").viewMode, ProjectViewMode.board)
        XCTAssertEqual(MacProjectViewPlan.list(sortBy: "when").viewMode, ProjectViewMode.list)
    }

    // MARK: The flat board's drop (spec rule 6)

    private func flatBoard() throws -> ProjectViewRule.View {
        var web = TaskList(id: "web", name: "Web")
        web.projectId = "p1"
        var a = Task(id: "a", title: "a")
        a.listIds = ["web"]
        a.lists = [web]
        var saved = TaskList(id: "project-view", name: "")
        saved.sortBy = "priority"
        return try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: [web], tasks: [a],
                                         view: saved, viewMode: ProjectViewMode.board, customStates: nil,
                                         currentUserId: nil, wide: true, now: Date())
    }

    /// ADEV-788: a card dropped on another column changes only its status; dropped in its own
    /// column it writes nothing, since a project keeps no order of its own.
    func testAFlatBoardDropChangesOnlyTheStatus_ADEV788() throws {
        let view = try flatBoard()
        let task = try XCTUnwrap(view.columns.flatMap(\.tasks).first { $0.id == "a" })
        let home = try XCTUnwrap(view.columns.first { $0.tasks.contains { $0.id == "a" } })
        let other = try XCTUnwrap(view.columns.first { $0.id != home.id })
        XCTAssertTrue(view.columns.allSatisfy { $0.sections.allSatisfy { $0.listId == nil } },
                      "not sorted by List: one section per column")
        XCTAssertEqual(MacProjectViewPlan.drop(task, onto: home, in: view), .none)
        XCTAssertEqual(MacProjectViewPlan.drop(task, onto: other, in: view), .status(columnId: other.id))
    }

    /// ADEV-764: the sort the menu shows is the saved one, or List when none is saved.
    func testTheMenuShowsTheSavedSortOrList_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.menuSort(savedSort: nil), ProjectViewRule.listSort)
        XCTAssertEqual(MacProjectViewPlan.menuSort(savedSort: "when"), "when")
    }
}
