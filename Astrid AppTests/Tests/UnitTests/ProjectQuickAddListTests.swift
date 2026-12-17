//  ProjectQuickAddListTests.swift
//  ADEV-927: a project's quick-add sheet offers a List picker, starting on the project's default
//  list, so a task can be added to any of the project's lists without opening the list.

import XCTest
@testable import Astrid_App

final class ProjectQuickAddListTests: XCTestCase {
    private func list(_ id: String, virtual: Bool = false) -> TaskList {
        var list = TaskList(id: id, name: id.uppercased())
        list.isVirtual = virtual ? true : nil
        return list
    }

    private lazy var lists = [list("web"), list("ios"), list("home"), list("today", virtual: true)]

    /// ADEV-927: the picker offers the project's lists, in the project's row order, that the
    /// viewer can see; a virtual list or one the viewer cannot see is never offered.
    func testADEV927_thePickerOffersTheProjectsRowsInOrder() {
        let choices = ProjectQuickAddList.choices(rowIds: ["ios", "gone", "today", "web"], lists: lists)
        XCTAssertEqual(choices.map(\.id), ["ios", "web"])
    }

    /// ADEV-927: one list is no choice, so the picker is not drawn.
    func testADEV927_aOneListProjectDrawsNoPicker() {
        XCTAssertFalse(ProjectQuickAddList.offersPicker(ProjectQuickAddList.choices(rowIds: ["ios"], lists: lists)))
        XCTAssertTrue(ProjectQuickAddList.offersPicker(ProjectQuickAddList.choices(rowIds: ["ios", "web"], lists: lists)))
    }

    /// ADEV-927: the picker starts on the project's default list (the core's choice); a list picked
    /// in it wins while it is still one of the project's, and the default comes back once it is not.
    func testADEV927_aPickedListWinsWhileItIsStillTheProjects() {
        let choices = ProjectQuickAddList.choices(rowIds: ["web", "ios"], lists: lists)
        let fallback = list("web")
        XCTAssertEqual(ProjectQuickAddList.target(picked: nil, choices: choices, fallback: fallback)?.id, "web")
        XCTAssertEqual(ProjectQuickAddList.target(picked: "ios", choices: choices, fallback: fallback)?.id, "ios")
        XCTAssertEqual(ProjectQuickAddList.target(picked: "home", choices: choices, fallback: fallback)?.id, "web",
                       "a list that is no longer one of the project's falls back to the default")
        XCTAssertNil(ProjectQuickAddList.target(picked: nil, choices: [], fallback: nil))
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
