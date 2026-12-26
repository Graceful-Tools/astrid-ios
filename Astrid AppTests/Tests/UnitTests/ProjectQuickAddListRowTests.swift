//  ProjectQuickAddListRowTests.swift
//  ADEV-927: a project's quick-add sheet offers a List row, starting on the project's default list,
//  so a task can be added to any of the project's lists without opening the list.
//  ADEV-933: the row is the core's answer (`projectViewNewTask` with `pickedListId`, core ADEV-930,
//  CONTRACTS D78). These replay the core's `project-view.json` fixtures through the Swift request.

import XCTest
@testable import Astrid_App

final class ProjectQuickAddListRowTests: XCTestCase {
    private func list(_ id: String, _ name: String, project: String? = "p1") -> TaskList {
        var list = TaskList(id: id, name: name)
        list.projectId = project; list.createdAt = Date(timeIntervalSince1970: id == "web" ? 1_000 : 2_000)  // Web is the older list (ADEV-1280)
        return list
    }

    private lazy var lists = [list("web", "Web"), list("ios", "iOS"), list("home", "Home", project: nil)]

    private func newTask(group: String? = nil, picked: String?, filter: String? = "list:web",
                         chosen: String? = "web", lists: [TaskList]? = nil) throws -> ProjectViewRule.NewTask {
        try ProjectViewRule.newTask(projectId: "p1", savedListIds: nil, lists: lists ?? self.lists,
                                    groupListId: group, pickedListId: picked,
                                    filterInLists: filter, defaultListId: chosen)
    }

    /// ADEV-933 (fixture `new-task/a-quick-add-pick-wins-over-the-filter-and-the-default`): the row
    /// offers the project's lists in row order, and a pick wins over the filter and the default.
    func testADEV933_aPickWinsOverTheFilterAndTheDefault() throws {
        let answer = try newTask(picked: "ios")
        XCTAssertEqual(answer, ProjectViewRule.NewTask(listId: "ios", choices: ["web", "ios"], offersPicker: true))
    }

    /// ADEV-933 (fixture `new-task/a-quick-add-pick-never-beats-the-group`): in a lane of a board
    /// grouped by list, the lane is the list: no row, and the pick does not move the task.
    func testADEV933_aPickNeverBeatsTheGroup() throws {
        let answer = try newTask(group: "web", picked: "ios")
        XCTAssertEqual(answer, ProjectViewRule.NewTask(listId: "web", choices: ["web", "ios"], offersPicker: false))
    }

    /// ADEV-933 (fixture `new-task/a-pick-no-longer-among-the-lists-falls-back`): a pick that is no
    /// longer one of the project's lists falls back to the default.
    func testADEV933_aPickNoLongerAmongTheListsFallsBack() throws {
        XCTAssertEqual(try newTask(picked: "home").listId, "web")
        XCTAssertEqual(try newTask(picked: nil, filter: nil, chosen: "ios").listId, "ios",
                       "no pick: the default list")
    }

    /// ADEV-927: one list is no choice, so the row is not drawn.
    func testADEV927_aOneListProjectDrawsNoListRow() throws {
        let answer = try newTask(picked: nil, filter: nil, chosen: nil, lists: [list("ios", "iOS")])
        XCTAssertEqual(answer.listId, "ios")
        XCTAssertFalse(answer.offersPicker)
    }

    /// ADEV-933: the sheet's List row is the answer's choices as lists, and nothing when the core
    /// says the row is not drawn.
    func testADEV933_theListRowIsTheChoicesOnlyWhenOffered() throws {
        let offered = try newTask(picked: nil)
        XCTAssertEqual(offered.listRow(lists: lists).map(\.id), ["web", "ios"])
        XCTAssertEqual(try newTask(group: "web", picked: nil).listRow(lists: lists), [])
        XCTAssertEqual(offered.list(in: lists)?.id, "web")
    }

    /// ADEV-927 (follow-up): the quick-add sheet's rows are List, Who, Priority, each marked with
    /// the task details' own icon, so the sheet reads like the details it fills in.
    func testADEV927_theSheetRowsUseTheDetailsMarksInOrder() {
        let rows = QuickAddSheetRows.rows(offersList: true, offersWho: true, offersPriority: true)
        XCTAssertEqual(rows, [.list, .who, .priority])
        XCTAssertEqual(QuickAddSheetRows.Row.list.mark, TaskFieldMark.lists)
        XCTAssertEqual(QuickAddSheetRows.Row.who.mark, TaskFieldMark.who)
        XCTAssertEqual(QuickAddSheetRows.Row.priority.mark, TaskFieldMark.priority)
        XCTAssertEqual(TaskFieldMark.priority, .glyph(PriorityGlyph.rowIcon))
        XCTAssertEqual(QuickAddSheetRows.rows(offersList: false, offersWho: true, offersPriority: false), [.who])
    }
}
