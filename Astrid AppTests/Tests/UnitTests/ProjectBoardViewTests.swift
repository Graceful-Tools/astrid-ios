import XCTest
@testable import Astrid_App

/// ADEV-751 (follow-up to ADEV-711; spec astrid-web `docs/specs/PROJECT_VIEW.md`): the project
/// view's board on iPhone and iPad. The list/board switch every list has, the core's
/// `groups[].columns` drawn with the board's paging, sections inside a column when sorted by List,
/// and what a drop writes (spec rule 6).
final class ProjectBoardViewTests: XCTestCase {
    private func list(_ id: String, _ name: String, project: String? = "p1") -> TaskList {
        var list = TaskList(id: id, name: name)
        list.projectId = project
        return list
    }

    private func task(_ id: String, in lists: [TaskList]) -> Task {
        var task = TestHelpers.createTestTask(id: id, title: id)
        task.listIds = lists.map(\.id)
        task.lists = lists
        return task
    }

    private lazy var web = list("web", "Web")
    private lazy var ios = list("ios", "iOS")
    private lazy var home = list("home", "Home", project: nil)
    private var lists: [TaskList] { [web, ios, home] }
    private var tasks: [Task] {
        [task("a", in: [web]), task("b", in: [home, ios, web]), task("c", in: [ios])]
    }

    private func board(sortBy: String? = nil) throws -> ProjectViewRule.View {
        var saved = TaskList(id: "project-view", name: "")
        saved.sortBy = sortBy
        return try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: lists,
                                         tasks: tasks, view: saved, viewMode: ProjectViewMode.board,
                                         customStates: nil, currentUserId: nil, wide: false,
                                         now: Date())
    }

    // MARK: The switch

    /// ADEV-751: a phone opens a project in list view (spec decision 4); the switch is kept per
    /// project on this device, beside the sort, until the server holds it (web ADEV-710).
    func testTheViewModeIsListUntilBoardIsChosen_ADEV751() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ProjectBoardViewTests"))
        defaults.removePersistentDomain(forName: "ProjectBoardViewTests")
        XCTAssertEqual(ProjectViewMode.saved(projectId: "p1", defaults: defaults), ProjectViewMode.list)
        ProjectViewMode.save(ProjectViewMode.board, projectId: "p1", defaults: defaults)
        XCTAssertEqual(ProjectViewMode.saved(projectId: "p1", defaults: defaults), ProjectViewMode.board)
        XCTAssertEqual(ProjectViewMode.saved(projectId: "p2", defaults: defaults), ProjectViewMode.list)
        ProjectViewMode.save(ProjectViewMode.list, projectId: "p1", defaults: defaults)
        XCTAssertEqual(ProjectViewMode.saved(projectId: "p1", defaults: defaults), ProjectViewMode.list)
    }

    // MARK: The board

    /// ADEV-751: board view is the project's columns, every task once, in one section per column.
    func testTheFlatBoardIsTheProjectsColumnsWithEveryTaskOnce_ADEV751() throws {
        let view = try board()
        XCTAssertEqual(view.viewMode, ProjectViewMode.board)
        XCTAssertGreaterThan(view.columns.count, 1, "Inbox, the statuses and Done")
        let placed = view.columns.flatMap { $0.sections.flatMap(\.tasks) }.map(\.id)
        XCTAssertEqual(placed.sorted(), ["a", "b", "c"], "each task once, on one column")
        for column in view.columns {
            XCTAssertEqual(column.sections.count, 1)
            XCTAssertNil(column.sections[0].listId)
        }
        let b = try XCTUnwrap(view.columns.flatMap { $0.sections.flatMap(\.tasks) }.first { $0.id == "b" })
        XCTAssertEqual(b.lists?.map(\.id), ["web", "ios", "home"], "cards carry the core's chips")
    }

    /// ADEV-751: sorted by List, on a phone, each column holds a section per list (spec: "in board
    /// view on a phone, as sections inside the column you are looking at"). A card in two lists
    /// is in both sections.
    func testSortedByListAColumnHoldsASectionPerList_ADEV751() throws {
        let view = try board(sortBy: ProjectViewRule.listSort)
        XCTAssertTrue(view.grouped)
        let inbox = try XCTUnwrap(view.columns.first { !$0.sections.flatMap(\.tasks).isEmpty })
        XCTAssertEqual(inbox.sections.map(\.listId), ["web", "ios"])
        XCTAssertEqual(inbox.sections.map(\.title), ["Web", "iOS"])
        XCTAssertEqual(inbox.sections[0].tasks.map(\.id), ["a", "b"])
        XCTAssertEqual(Set(inbox.sections[1].tasks.map(\.id)), ["b", "c"])
    }

    // MARK: Drops (spec rule 6)

    private func column(_ id: String, _ sections: [(String?, [String])]) -> ProjectViewRule.BoardColumn {
        let byId = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        return ProjectViewRule.BoardColumn(
            column: ProjectBoardColumn(id: id, name: id, description: "", kind: .status),
            sections: sections.map { listId, ids in
                ProjectViewRule.Section(listId: listId, title: listId, tasks: ids.compactMap { byId[$0] })
            })
    }

    /// ADEV-751: in the flat board, a card dropped on another column changes its status, and one
    /// dropped in its own column changes nothing: a project stores no order of its own.
    func testAFlatDropMovesColumnsAndNeverReorders_ADEV751() {
        let doing = column("doing", [(nil, ["a", "c"])])
        XCTAssertEqual(ProjectBoardDrop.plan(task: tasks[0], from: "doing", onto: doing, at: 0), .none)
        XCTAssertEqual(ProjectBoardDrop.plan(task: tasks[0], from: "inbox", onto: doing, at: 1),
                       .status(columnId: "doing"))
    }

    /// ADEV-751: sorted by List, a drop inside a section of a list the card is in writes that
    /// list's order, at the slot within the section; a drop in another list's section only moves
    /// the column.
    func testASectionDropWritesThatListsOrder_ADEV751() {
        let doing = column("doing", [("web", ["a", "b"]), ("ios", ["b", "c"])])
        XCTAssertEqual(ProjectBoardDrop.plan(task: tasks[2], from: "inbox", onto: doing, at: 3),
                       .reorder(columnId: "doing", listId: "ios", index: 1))
        XCTAssertEqual(ProjectBoardDrop.plan(task: tasks[0], from: "doing", onto: doing, at: 1),
                       .reorder(columnId: "doing", listId: "web", index: 1))
        XCTAssertEqual(ProjectBoardDrop.plan(task: tasks[0], from: "inbox", onto: doing, at: 3),
                       .status(columnId: "doing"), "a is not in iOS: the column changes, no order")
        XCTAssertEqual(ProjectBoardDrop.plan(task: tasks[0], from: "doing", onto: doing, at: 3),
                       .none)
    }
}
