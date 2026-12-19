//  ComposerRuleTests.swift
//  ADEV-957: every quick add draws from the core's composer model (core ADEV-943). These replay the
//  core's `contracts/fixtures/composer.json` cases through the Swift request, so a drift between
//  the app's wire shape and the core's rule fails here. They replace the
//  `project-composer-has-no-list-picker` source contract.

import XCTest
@testable import Astrid_App

final class ComposerRuleTests: XCTestCase {
    private func list(_ id: String, _ name: String, owner: String = "me",
                      privacy: TaskList.Privacy? = nil, color: String? = "#ef4444") -> TaskList {
        var list = TaskList(id: id, name: name)
        list.ownerId = owner
        list.privacy = privacy
        list.color = color
        return list
    }

    private lazy var work = list("a", "Work")
    private lazy var home = list("b", "Home")
    private lazy var recipes = list("p", "Recipes", owner: "someone-else", privacy: .PUBLIC, color: nil)

    private func ask(_ surface: ComposerRule.Surface, list: TaskList? = nil, lists: [TaskList] = [],
                     statusRole: String? = nil, me: String? = "me",
                     width: ComposerRule.WidthClass = .regular) throws -> ComposerRule.Composer {
        try ComposerRule.ask(surface: surface, list: list, lists: lists, statusRole: statusRole,
                             currentUserId: me, widthClass: width)
    }

    private let fullRows: [ComposerRule.RowId] = [.who, .priority, .due]

    /// fixture `list/the-owner-adds-and-the-new-task-opens`
    func testADEV957_aListHasNoListRowAndOpensTheNewTask() throws {
        let composer = try ask(.list, list: work)
        XCTAssertTrue(composer.canAdd)
        XCTAssertFalse(composer.copyOnly)
        XCTAssertEqual(composer.rowIds, fullRows)
        XCTAssertEqual(composer.afterCreate, .openTask)
        XCTAssertEqual(composer.defaults.listId, "a")
        XCTAssertFalse(composer.defaults.followsPickedList)
        XCTAssertEqual(composer.placeholder, .init(key: "tasks.addTaskShort", listName: nil))
        XCTAssertEqual(composer.layout, "twoColumn")
        XCTAssertEqual(composer.placement, "inline")
    }

    /// fixtures `list/wide-names-the-list-in-the-prompt`, `list/compact-is-fixed-to-the-bottom`
    func testADEV957_widthDecidesThePromptAndPlacement() throws {
        let wide = try ask(.list, list: work, width: .wide)
        XCTAssertEqual(wide.placeholder, .init(key: "tasks.addTaskToList", listName: "Work"))
        XCTAssertEqual(wide.layout, "threeColumn")
        let compact = try ask(.list, list: work, width: .compact)
        XCTAssertTrue(compact.fixedToBottom)
        XCTAssertEqual(compact.placeholder.key, "tasks.addTaskPlaceholder")
    }

    /// fixture `list/my-tasks-needs-only-a-signed-in-viewer`
    func testADEV957_myTasksNeedsOnlyASignedInViewer() throws {
        let composer = try ask(.list)
        XCTAssertTrue(composer.canAdd)
        XCTAssertNil(composer.defaults.listId)
        XCTAssertEqual(composer.rowIds, fullRows)
    }

    /// fixtures `list/a-read-only-public-list-is-copy-only`, `list/nobody-signed-in-can-neither-add-nor-copy`
    func testADEV957_theGate() throws {
        let copy = try ask(.list, list: recipes)
        XCTAssertFalse(copy.canAdd)
        XCTAssertTrue(copy.copyOnly)
        XCTAssertEqual(copy.rows, [])
        let nobody = try ask(.list, list: work, me: nil)
        XCTAssertFalse(nobody.canAdd)
        XCTAssertFalse(nobody.copyOnly)
    }

    /// fixture `boardColumn/is-inline-carries-its-status-and-stays`
    func testADEV957_aBoardColumnIsInlineCarriesItsStatusAndStays() throws {
        let composer = try ask(.boardColumn, list: work, statusRole: "doing", width: .compact)
        XCTAssertEqual(composer.placement, "inline")
        XCTAssertEqual(composer.defaults.statusRole, "doing")
        XCTAssertEqual(composer.afterCreate, .stay)
        XCTAssertEqual(composer.placeholder.key, "tasks.addNewTask")
    }

    /// fixtures `project/several-lists-offer-the-list-row-and-stay`, `project/one-list-has-nothing-to-choose`
    func testADEV957_aProjectOffersTheListRowOnlyWithAChoice() throws {
        let several = try ask(.project, lists: [work, home])
        XCTAssertEqual(several.rowIds, [.list, .who, .priority, .due])
        XCTAssertEqual(several.listChoices, [.init(id: "a", name: "Work", color: "#ef4444"),
                                             .init(id: "b", name: "Home", color: "#ef4444")])
        XCTAssertEqual(several.listChoices(in: [home, work]).map(\.id), ["a", "b"], "the core's order")
        XCTAssertTrue(several.defaults.followsPickedList)
        XCTAssertNil(several.defaults.listId)
        XCTAssertEqual(several.afterCreate, .stay)

        let one = try ask(.project, lists: [work])
        XCTAssertEqual(one.rowIds, fullRows)
        XCTAssertEqual(one.defaults.listId, "a")
        XCTAssertFalse(one.defaults.followsPickedList)
    }

    /// fixture `project/lists-the-viewer-cannot-add-to-are-not-offered`
    func testADEV957_listsTheViewerCannotAddToAreNotOffered() throws {
        let composer = try ask(.project, lists: [work, recipes])
        XCTAssertEqual(composer.rowIds, fullRows)
        XCTAssertEqual(composer.defaults.listId, "a")
    }

    /// fixture `projectBoardColumn/offers-the-list-row-inside-the-column`
    func testADEV957_aProjectBoardColumnOffersTheListRow() throws {
        let composer = try ask(.projectBoardColumn, lists: [work, home], statusRole: "todo", width: .wide)
        XCTAssertEqual(composer.rowIds, [.list, .who, .priority, .due])
        XCTAssertEqual(composer.defaults.statusRole, "todo")
        XCTAssertEqual(composer.placeholder.key, "tasks.addTaskToCurrentList")
        XCTAssertEqual(composer.afterCreate, .stay)
    }

    /// fixtures `share/chooses-a-list-and-has-no-who-row`, `globalEntry/offers-the-list-row-and-opens-the-task`
    func testADEV957_shareAndGlobalEntry() throws {
        let share = try ask(.share, lists: [work], width: .compact)
        XCTAssertEqual(share.rowIds, [.list, .priority, .due])
        XCTAssertEqual(share.defaults.listId, "a")
        XCTAssertTrue(share.defaults.followsPickedList)

        let global = try ask(.globalEntry, lists: [work, home])
        XCTAssertEqual(global.rowIds, [.list, .who, .priority, .due])
        XCTAssertEqual(global.afterCreate, .openTask)
    }

    // MARK: - ADEV-962: the Mac global entry

    /// The ⌥Space window files into every list the person may add to, never a saved filter, and
    /// with nothing picked it is My Tasks; a create opens the new task.
    func testADEV962_globalEntryOffersEveryListTheViewerMayAddToButNotASavedFilter() throws {
        var filter = list("f", "Due this week")
        filter.isVirtual = true
        let composer = try ComposerRule.globalEntry(lists: [work, filter, recipes, home],
                                                    currentUserId: "me")
        XCTAssertEqual(composer.listChoices.map(\.id), ["a", "b"],
                       "a saved filter is no destination; a read-only list takes no new task")
        XCTAssertEqual(composer.rowIds, [.list, .who, .priority, .due])
        XCTAssertNil(composer.defaults.listId, "nothing picked is My Tasks")
        XCTAssertTrue(composer.defaults.followsPickedList)
        XCTAssertTrue(composer.opensNewTask)
    }

    /// Nobody signed in may not add from the global entry either.
    func testADEV962_globalEntrySignedOutCannotAdd() throws {
        let composer = try ComposerRule.globalEntry(lists: [work], currentUserId: nil)
        XCTAssertFalse(composer.canAdd)
    }
}
