//  ProjectViewComposerTests.swift
//  ADEV-765 (ADEV-751 follow-up; spec astrid-web `docs/specs/PROJECT_VIEW.md`, rules 2 and 7):
//  the project view's default list, where its composer puts a new task, and the status pill on its
//  list rows.

import XCTest
import AstridCore
@testable import Astrid_App

final class ProjectViewComposerTests: XCTestCase {
    private func list(_ id: String, _ name: String, project: String? = "p1") -> TaskList {
        var list = TaskList(id: id, name: name)
        list.projectId = project; list.createdAt = Date(timeIntervalSince1970: id == "web" ? 1_000 : 2_000)  // Web is the older list (ADEV-1280)
        return list
    }

    private lazy var lists = [list("web", "Web"), list("ios", "iOS"), list("home", "Home", project: nil)]

    private func target(group: String? = nil, filter: String? = nil, chosen: String? = nil) throws -> String? {
        try ProjectViewRule.newTaskListId(projectId: "p1", savedListIds: nil, lists: lists,
                                          groupListId: group, filterInLists: filter, defaultListId: chosen)
    }

    /// ADEV-765: rule 7, in order — the section, else the one list filtered to, else the default.
    func testADEV765_aNewTaskGoesToTheSectionThenTheFilterThenTheDefault() throws {
        XCTAssertEqual(try target(group: "ios"), "ios")
        XCTAssertEqual(try target(filter: "list:ios"), "ios")
        XCTAssertEqual(try target(filter: "list:home"), "web", "a filter to a list outside the project is ignored")
        XCTAssertEqual(try target(chosen: "ios"), "ios")
    }

    /// ADEV-765: the default is the first list until one is chosen, and the first again once the
    /// chosen one is gone.
    func testADEV765_theDefaultListFallsBackToTheFirst() throws {
        XCTAssertEqual(try target(), "web")
        XCTAssertEqual(try target(chosen: "gone"), "web")
    }

    /// ADEV-765: the project view's answer names the chosen default list.
    func testADEV765_theProjectViewCarriesTheChosenDefault() throws {
        let view = try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: lists, tasks: [],
                                             view: nil, defaultListId: "ios", customStates: nil,
                                             currentUserId: nil, wide: false, now: Date())
        XCTAssertEqual(view.defaultListId, "ios")
    }

    // MARK: - Status pill (spec rule 2)

    private func task(in listIds: [String], statusRole: String? = nil) -> Task {
        var task = Task(id: "t", title: "t")
        task.listIds = listIds
        task.statusRole = statusRole
        return task
    }

    /// ADEV-765: a project view's row carries its board status, like a list view of the board.
    func testADEV765_aProjectRowCarriesItsStatusPill() {
        XCTAssertEqual(TaskBoardStatus.inProject(task(in: ["ios"], statusRole: "doing"), projectId: "p1",
                                                 lists: lists, projects: [])?.kind, .doing)
        XCTAssertEqual(TaskBoardStatus.inProject(task(in: ["home", "web"]), projectId: "p1",
                                                 lists: lists, projects: [])?.kind, .inbox)
    }

    /// ADEV-765: a task on no list of the project draws no pill in it.
    func testADEV765_aTaskOutsideTheProjectDrawsNoPill() {
        XCTAssertNil(TaskBoardStatus.inProject(task(in: ["home"], statusRole: "doing"), projectId: "p1",
                                               lists: lists, projects: []))
        XCTAssertNil(TaskBoardStatus.inProject(task(in: ["ios"], statusRole: "doing"), projectId: "p2",
                                               lists: lists, projects: []))
    }

    /// ADEV-955: one answer for "which pill does a row draw", asked by the iOS row and the Mac row
    /// alike. The Mac row asked only `inView`, so the Mac project list view drew no pill while
    /// iOS's drew one on every row.
    @MainActor
    func testADEV955_aRowsPillIsTheProjectsInAProjectViewAndTheListsOtherwise() {
        let doing = task(in: ["ios"], statusRole: "doing")
        XCTAssertEqual(TaskBoardStatus.onRow(doing, viewingProjectId: "p1", viewingListIds: [],
                                             lists: lists, projects: [])?.kind, .doing,
                       "a project view's row draws the task's column")
        XCTAssertEqual(TaskBoardStatus.onRow(doing, viewingProjectId: nil, viewingListIds: ["ios"],
                                             lists: lists, projects: [])?.kind, .doing,
                       "a list view of the board draws it too")
        XCTAssertNil(TaskBoardStatus.onRow(doing, viewingProjectId: nil, viewingListIds: [],
                                           lists: lists, projects: []),
                     "My Tasks, search and the like draw none (ADEV-720)")
        XCTAssertNil(TaskBoardStatus.onRow(doing, viewingProjectId: "p2", viewingListIds: [],
                                           lists: lists, projects: []),
                     "another project's view draws none")
    }
}

/// ADEV-765: the default list is saved with the person's project view, through the core.
@MainActor
final class ProjectDefaultListServiceTests: XCTestCase {
    private final class Core: @unchecked Sendable {
        var commands: [[String: Any]] = []
        var answer: (([String: Any]) throws -> ProjectBoardRowsService.Answer)!

        func run(_ command: CoreCommand) throws -> ProjectBoardRowsService.Answer {
            let data = try JSONEncoder().encode(command)
            commands.append(try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:])
            return try answer(commands.last ?? [:])
        }
    }

    private struct Refused: Error {}

    private func answer(defaultListId: String?) -> ProjectBoardRowsService.Answer {
        var view = ProjectBoardRowsService.ProjectView()
        view.defaultListId = defaultListId
        return .init(projectId: "p", savedListIds: nil, rowListIds: ["a", "b"], candidateListIds: [],
                     canAddRow: true, view: view, fromCache: false)
    }

    func testADEV765_choosingTheDefaultListSavesOnlyThatField() async throws {
        let core = Core()
        core.answer = { _ in self.answer(defaultListId: "b") }
        let service = ProjectBoardRowsService(run: { try core.run($0) })

        await service.saveDefaultList("b", projectId: "p")

        let save = try XCTUnwrap(core.commands.last)
        XCTAssertEqual(save["kind"] as? String, "saveProjectBoardRows")
        XCTAssertEqual(save["view"] as? [String: String], ["defaultListId": "b"])
        XCTAssertEqual(service.defaultListId(projectId: "p"), "b")
    }

    func testADEV765_aRefusedDefaultListSaveGoesBack() async throws {
        let core = Core()
        core.answer = { _ in self.answer(defaultListId: "a") }
        let service = ProjectBoardRowsService(run: { try core.run($0) })
        await service.load(projectId: "p")
        core.answer = { _ in throw Refused() }

        await service.saveDefaultList("b", projectId: "p")

        XCTAssertEqual(service.defaultListId(projectId: "p"), "a")
        XCTAssertEqual(service.saveFailed, "p")
    }
}
