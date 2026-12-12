import XCTest
import SwiftUI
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

    // MARK: Adding a task (ADEV-828)

    /// ADEV-828: list view adds a task with the list column's bar; the boards add from each
    /// column instead, so they draw no project-wide bar.
    func testOnlyListViewHasTheAddBar_ADEV828() {
        XCTAssertTrue(MacProjectViewPlan.list(sortBy: "auto").showsAddBar)
        XCTAssertTrue(MacProjectViewPlan.list(sortBy: ProjectViewRule.listSort).showsAddBar)
        XCTAssertFalse(MacProjectViewPlan.lanes.showsAddBar)
        XCTAssertFalse(MacProjectViewPlan.board(sortBy: "priority").showsAddBar)
    }

    /// ADEV-828 (reopened): the board in a sort other than List had no way to add a task. Like a
    /// list's board, every column but Done gets an Add-a-task field at its foot.
    func testTheFlatBoardAddsUnderEachColumnButDone_ADEV828() {
        func column(_ id: String, _ kind: ProjectBoardColumnKind) -> ProjectBoardColumn {
            ProjectBoardColumn(id: id, name: id, description: "", kind: kind)
        }
        XCTAssertTrue(MacProjectViewPlan.board(sortBy: "priority").addsUnderColumns)
        XCTAssertTrue(MacProjectViewPlan.lanes.addsUnderColumns)
        XCTAssertFalse(MacProjectViewPlan.list(sortBy: "auto").addsUnderColumns)
        XCTAssertTrue(MacProjectViewPlan.columnAdds(column("ready", .status)))
        XCTAssertFalse(MacProjectViewPlan.columnAdds(column("done", .done)))
    }

    /// ADEV-828: the project's bar sits at the bottom of the view, as Jon asked and as iPhone's
    /// project composer does (ADEV-765).
    func testTheProjectAddBarSitsAtTheBottom_ADEV828() {
        XCTAssertEqual(MacProjectViewPlan.addBarPlacement, .bottom)
    }

    /// ADEV-828: with no list picked in the menu, the task goes where the core says (spec rule 7):
    /// the person's default list while it is one of the project's, else the first.
    func testANewTaskGoesToTheCoresList_ADEV828() throws {
        var web = TaskList(id: "web", name: "Web")
        web.projectId = "p1"
        var ios = TaskList(id: "ios", name: "iOS")
        ios.projectId = "p1"
        let lists = [web, ios]
        XCTAssertEqual(MacProjectViewPlan.newTaskList(projectId: "p1", picked: nil, rowIds: ["web", "ios"],
                                                      savedListIds: nil, lists: lists,
                                                      filterInLists: nil, defaultListId: "ios")?.id, "ios")
        XCTAssertEqual(MacProjectViewPlan.newTaskList(projectId: "p1", picked: "web", rowIds: ["web", "ios"],
                                                      savedListIds: nil, lists: lists,
                                                      filterInLists: nil, defaultListId: "ios")?.id, "web",
                       "a list picked in the menu wins while it is still one of the project's")
        XCTAssertEqual(MacProjectViewPlan.newTaskList(projectId: "p1", picked: "gone", rowIds: ["web", "ios"],
                                                      savedListIds: nil, lists: lists,
                                                      filterInLists: nil, defaultListId: "ios")?.id, "ios",
                       "a pick that is no longer the project's falls back to the core")
    }

    /// ADEV-764: the sort the menu shows is the saved one, or List when none is saved.
    func testTheMenuShowsTheSavedSortOrList_ADEV764() {
        XCTAssertEqual(MacProjectViewPlan.menuSort(savedSort: nil), ProjectViewRule.listSort)
        XCTAssertEqual(MacProjectViewPlan.menuSort(savedSort: "when"), "when")
    }

    // MARK: The details beside a flat board card (ADEV-868)

    /// ADEV-868: "task details on project board view doesn't have the arrow pointing at the card
    /// like task details on list board view." The open card on the flat board reports where it is,
    /// as a list board's card does, so the pop-out docks beside it with its arrow on the card.
    /// Before, the card reported nothing: the pop-out docked at the window's edge with no arrow.
    @MainActor
    func testTheOpenFlatBoardCardReportsItsFrame_ADEV868() throws {
        let view = try flatBoard()
        final class Box { var frame: CGRect? }
        let box = Box()
        let board = MacProjectFlatBoardView(view: view, doneSince: .constant(.all), selectedTaskId: "a",
                                            onOpenTask: { _, _ in }, onToggle: { _ in })
            .onPreferenceChange(MacSelectedCardFrameKey.self) { box.frame = $0 }
            .frame(width: 1200, height: 700)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: board)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let frame = try XCTUnwrap(box.frame, "the open card reports its frame to the pop-out")
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
        window.close()
    }
}
