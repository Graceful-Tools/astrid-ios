//  MacProjectSortFiltersTests.swift
//  ADEV-1440: a project on the Mac has the filters a list has. Sorted by List its board is lanes,
//  each a list's own board, so a lane is told which cards the project's filters leave.

import XCTest
@testable import Astrid_Mac

@MainActor
final class MacProjectSortFiltersTests: XCTestCase {

    private func list(_ id: String) -> TaskList {
        var list = TaskList(id: id, name: id)
        list.projectId = "p"
        return list
    }

    func testALaneDrawsOnlyWhatTheProjectsFiltersLeave_ADEV1440() {
        var urgent = Task(id: "urgent", title: "urgent"), quiet = Task(id: "quiet", title: "quiet")
        urgent.priority = .high
        urgent.listIds = ["web"]
        quiet.listIds = ["web"]
        let saved = ProjectBoardRowsService.ProjectView().applying([.filterPriority: "3"])
        let keeps = ProjectViewRule.laneKeeps(
            projectId: "p", listId: "web", view: ProjectViewRule.savedView(saved, sortBy: ProjectViewRule.listSort),
            lists: [list("web"), list("ios")], tasks: [urgent, quiet], currentUserId: "me", now: Date())
        XCTAssertEqual(keeps, ["urgent"])

        let row = MacProjectBoardRow(projectId: "p", list: list("web"), selectedTaskId: nil,
                                     onRemove: {}, onOpenTask: { _, _ in }, keeps: keeps)
        XCTAssertEqual(row.board.keeps, ["urgent"], "the lane's board is told")
        let unfiltered = MacProjectBoardRow(projectId: "p", list: list("web"), selectedTaskId: nil,
                                            onRemove: {}, onOpenTask: { _, _ in })
        XCTAssertNil(unfiltered.board.keeps, "no filter draws every card")
    }

    /// List Settings and the project draw one set of rows.
    func testTheListAndTheProjectShareTheFilterRows_ADEV1440() throws {
        for file in ["MacFilterSheet", "MacProjectSortFilters"] {
            let source = try RepositoryLocator.source(at: "Astrid Mac/Views/\(file).swift")
            XCTAssertTrue(source.contains("MacSortFilterRows("), file)
        }
        let project = try RepositoryLocator.source(at: "Astrid Mac/Views/MacProjectSortFilters.swift")
        XCTAssertFalse(project.contains("MacFilterRows.row("), "no filter row of its own")
    }
}
