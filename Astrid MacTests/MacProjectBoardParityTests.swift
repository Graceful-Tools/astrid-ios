//  MacProjectBoardParityTests.swift
//  ADEV-876: "[mac] project board doesn't look exactly like the list board view. Make sure you
//  reused the list view. e.g. background and boarder of cards. Interactions, and extra "add task
//  to" selector and header sort tools."
//
//  The flat project board drew a list row on each card (a card of its own inside the column's
//  tile, without the board card's leading control, hover or menu), an "Adding to" menu over the
//  board, and a List View / Board View / Sort By strip where a list has its title-bar controls.

import XCTest
@testable import Astrid_Mac

final class MacProjectBoardParityTests: XCTestCase {

    /// The flat board draws the list board's own card, not a list row.
    func testTheFlatBoardDrawsTheListBoardsCard_ADEV876() throws {
        let flat = try RepositoryLocator.source(at: "Astrid Mac/Views/MacProjectFlatBoardView.swift")
        XCTAssertTrue(flat.contains("MacBoardCard("), "the project board's card is the list board's")
        XCTAssertFalse(flat.contains("MacTaskRow("), "no list row drawn as a card")
        let board = try RepositoryLocator.source(at: "Astrid Mac/Views/MacBoardView.swift")
        XCTAssertTrue(board.contains("MacBoardCard("), "the list board draws the same card")
        XCTAssertTrue(board.contains("struct MacBoardCard: View"))
    }

    /// The card acts for the task's own list (menu, full screen, members).
    func testAFlatCardActsForItsTasksFirstList_ADEV876() {
        var task = Task(id: "t", title: "T", completed: false)
        task.listIds = ["ios", "web"]
        XCTAssertEqual(MacProjectViewPlan.cardListId(task), "ios")
        task.listIds = nil
        XCTAssertEqual(MacProjectViewPlan.cardListId(task), "")
    }

    /// No "Adding to" menu: a new task joins the project's default list, the core's pick.
    func testNoAddingToMenu_ADEV876() throws {
        XCTAssertFalse(MacProjectViewPlan.offersAddToListMenu)
        let source = try RepositoryLocator.source(at: "Astrid Mac/Views/MacProjectBoardView.swift")
        XCTAssertFalse(source.contains("project_view.adding_to"), "the menu is gone")
    }

    /// The project's List/Board switch and sort are in the title bar, as a list's are, and a
    /// project shows nothing of a list's there.
    func testAProjectsViewControlsAreInTheTitleBar_ADEV876() throws {
        XCTAssertTrue(MacProjectViewPlan.viewControlsInTitleBar)
        XCTAssertEqual(MacListChrome.titleBarGroups(showsModePicker: false, hasSelection: true, isRealList: false,
                                                    isMyTasks: false, isListMode: true, isProject: true),
                       [[.projectView]])
        let source = try RepositoryLocator.source(at: "Astrid Mac/Views/MacProjectBoardView.swift")
        XCTAssertFalse(source.contains("viewControls\n            Spacer()"), "no strip of view controls over the board")
        XCTAssertTrue(source.contains("MacViewMode.symbol(for: .board)"), "the list picker's glyphs")
    }

    /// ADEV-955: a project's list view draws each row's board column, as iOS's does. The Mac row
    /// asked only the list-view rule and was never told the project, so it drew no pill there.
    func testAProjectListRowDrawsItsBoardStatus_ADEV955() throws {
        let row = try RepositoryLocator.source(at: "Astrid Mac/Views/MacTaskRow.swift")
        XCTAssertTrue(row.contains("TaskBoardStatus.onRow("), "the row asks the rule iOS's row asks")
        XCTAssertFalse(row.contains("TaskBoardStatus.inView("), "not a list-view-only copy")
        let project = try RepositoryLocator.source(at: "Astrid Mac/Views/MacProjectBoardView.swift")
        XCTAssertTrue(project.contains("viewingProjectId: projectId"), "the project list view names its project")
    }
}
