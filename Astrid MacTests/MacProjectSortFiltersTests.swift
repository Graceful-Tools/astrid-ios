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

    /// Board State on the Mac (ADEV-1451): a list and a project offer it as one row, with the
    /// board's own columns, and a lane drops the cards of a state the project hides.
    func testAListAndAProjectOfferBoardStateAndALaneFollowsIt_ADEV1451() throws {
        let projects = [Project(id: "p", name: "P", customStates: [ProjectCustomState(role: "custom-qa", name: "QA")])]
        let saved = ProjectBoardRowsService.ProjectView().applying([.filterHiddenStatuses: "custom-qa"])
        let view = ProjectViewRule.savedView(saved, sortBy: ProjectViewRule.listSort)
        var hiding = list("web")
        hiding.filterHiddenStatuses = "custom-qa"
        let ofAProject = ListSortFilterChoices.projectRows(
            projectId: "p", savedListIds: nil, view: view, lists: [list("web"), list("ios")],
            projects: projects, people: [], wide: true)
        let ofAList = ListSortFilterChoices.listRows(
            hiding, lists: [], projects: projects, people: [], policyStated: false)
        XCTAssertEqual(ofAProject.map(\.field), ofAList.map(\.field), "one set of rows, in one order")
        for rows in [ofAProject, ofAList] {
            let row = try XCTUnwrap(rows.first { $0.field == .filterHiddenStatuses })
            guard case .multi(let states) = row.control else { return XCTFail("Board state is a multi-select") }
            let qa = try XCTUnwrap(states.toggles.first { $0.id == "custom-qa" })
            XCTAssertEqual(qa.label, "QA")
            XCTAssertFalse(qa.isShown)
            XCTAssertNil(qa.value, "showing the only hidden state shows everything")
        }

        var checking = Task(id: "checking", title: "checking"), idea = Task(id: "idea", title: "idea")
        checking.statusRole = "custom-qa"
        checking.listIds = ["web"]
        idea.listIds = ["web"]
        XCTAssertEqual(ProjectViewRule.laneKeeps(
            projectId: "p", listId: "web", view: view, lists: [list("web"), list("ios")],
            tasks: [checking, idea], currentUserId: "me", now: Date()), ["idea"])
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
