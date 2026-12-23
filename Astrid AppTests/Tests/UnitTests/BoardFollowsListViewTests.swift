//  BoardFollowsListViewTests.swift
//  ADEV-702 — the board follows the opened list's sort and filters (core ADEV-695, CONTRACTS D76).
//  The same list shows the same open cards as a list and as a board: priority, due date, assignee,
//  repeating and "in lists" (including another list by id, `list:<id>`) keep a card; a sort other
//  than manual orders a column. Completion stays the board's: Done and its window decide.

import XCTest
import AstridCore
@testable import Astrid_App

@MainActor
final class BoardFollowsListViewTests: XCTestCase {

    private func task(_ id: String, priority: Task.Priority = .none, lists: [String] = ["board"],
                      assignee: String? = nil, completed: Bool = false) -> Task {
        var t = Task(id: id, title: id, completed: completed)
        t.listIds = lists
        t.priority = priority
        t.assigneeId = assignee
        t.updatedAt = Date().addingTimeInterval(-60)
        return t
    }

    private func boardList(_ configure: (inout TaskList) -> Void = { _ in }) -> TaskList {
        var list = TaskList(id: "board", name: "Board")
        list.projectId = "p1"
        configure(&list)
        return list
    }

    private func inbox(_ tasks: [Task], board: TaskList, extra: [TaskList] = []) throws -> [String] {
        try column(VIRTUAL_INBOX_COLUMN_ID, tasks, board: board, extra: extra)
    }

    private func column(_ id: String, _ tasks: [Task], board: TaskList, extra: [TaskList] = []) throws -> [String] {
        let session = try CoreBoardFixture.session(tasks: tasks, lists: [board] + extra,
                                                   projects: [Project(id: "p1", name: "Board")])
        let columns = try CoreBoardFixture.drawn(session, listId: board.id)
        return columns.first { $0.id == id }?.ids ?? []
    }

    func testADEV702_priorityFilterNarrowsTheBoard() throws {
        let board = boardList { $0.filterPriority = "3" }
        let ids = try inbox([task("high", priority: .high), task("low", priority: .low)], board: board)
        XCTAssertEqual(ids, ["high"])
    }

    func testADEV702_assigneeFilterNarrowsTheBoard() throws {
        let board = boardList { $0.filterAssignee = "unassigned" }
        let ids = try inbox([task("mine", assignee: "someone"), task("nobody's")], board: board)
        XCTAssertEqual(ids, ["nobody's"])
    }

    func testADEV702_dueDateFilterNarrowsTheBoard() throws {
        let board = boardList { $0.filterDueDate = "no_date" }
        var dated = task("dated")
        dated.dueDateTime = Date().addingTimeInterval(86_400)
        let ids = try inbox([dated, task("undated")], board: board)
        XCTAssertEqual(ids, ["undated"])
    }

    /// "Filter the board by another list": in lists names a second list, regular or label.
    func testADEV702_inListsNamingAnotherListNarrowsTheBoard() throws {
        var label = TaskList(id: "label", name: "Urgent")
        label.listType = "label"
        let board = boardList { $0.filterInLists = "list:label" }
        let ids = try inbox([task("tagged", lists: ["board", "label"]), task("plain")],
                            board: board, extra: [label])
        XCTAssertEqual(ids, ["tagged"])
    }

    /// A sort other than manual orders the column; the manual order no longer does.
    func testADEV702_aNonManualSortOrdersTheColumn() throws {
        let board = boardList {
            $0.sortBy = "priority"
            $0.manualSortOrder = ["low", "high"]
        }
        let ids = try inbox([task("low", priority: .low), task("high", priority: .high)], board: board)
        XCTAssertEqual(ids, ["high", "low"])
    }

    /// Manual keeps the manual order, as before.
    func testADEV702_manualSortKeepsTheManualOrder() throws {
        let board = boardList {
            $0.sortBy = "manual"
            $0.manualSortOrder = ["low", "high"]
        }
        let ids = try inbox([task("low", priority: .low), task("high", priority: .high)], board: board)
        XCTAssertEqual(ids, ["low", "high"])
    }

    /// Completion is the board's: the list's "hide completed" does not empty Done, but the other
    /// filters still apply to a finished card.
    func testADEV702_doneIgnoresTheCompletionFilterButKeepsTheOthers() throws {
        let board = boardList {
            $0.filterCompletion = "incomplete"
            $0.filterPriority = "3"
        }
        let ids = try column(VIRTUAL_DONE_COLUMN_ID,
                             [task("done-high", priority: .high, completed: true),
                              task("done-low", priority: .low, completed: true)], board: board)
        XCTAssertEqual(ids, ["done-high"])
    }

    // MARK: - "Filters are on", the same as a list and as a board

    func testADEV702_filtersAreOnWhenAnyBoardFilterIsSet() {
        XCTAssertFalse(ListViewFilters.hidesTasksOnBoard(boardList()))
        XCTAssertFalse(ListViewFilters.hidesTasksOnBoard(boardList {
            $0.filterPriority = "all"; $0.filterInLists = "dont_filter"; $0.sortBy = "priority"
        }), "the sort hides nothing")
        XCTAssertTrue(ListViewFilters.hidesTasksOnBoard(boardList { $0.filterPriority = "3" }))
        XCTAssertTrue(ListViewFilters.hidesTasksOnBoard(boardList { $0.filterInLists = "list:label" }))
        XCTAssertTrue(ListViewFilters.hidesTasksOnBoard(boardList { $0.filterRepeating = "daily" }))
    }

    /// The board decides completion itself, so "hide completed" is a filter only on the list.
    func testADEV702_completionFilterIsOnlyTheListViews() {
        let list = boardList { $0.filterCompletion = "incomplete" }
        XCTAssertTrue(ListViewFilters.hidesTasks(list, onBoard: false))
        XCTAssertFalse(ListViewFilters.hidesTasks(list, onBoard: true))
    }

    /// That difference is why the settings button may not swap its glyph with the filters: it
    /// changed as the view did. One gear for every view and platform; `check:contracts`
    /// (`settings-gear-one-colour`) holds its colour.
    func testADEV1165_theSettingsButtonIsTheGearInEveryView() {
        XCTAssertEqual(ListViewFilters.settingsSymbol, "gearshape")
    }

    // MARK: - ADEV-740: the header marks a filtered view, on My Tasks too

    func testADEV740_myTasksIsFilteredWhenAnyPreferenceHidesTasks() {
        XCTAssertFalse(ListViewFilters.hidesTasks(MyTasksPreferences()))
        XCTAssertFalse(ListViewFilters.hidesTasks(MyTasksPreferences(
            filterPriority: nil, filterAssignee: nil, filterDueDate: nil, filterCompletion: nil)))
        XCTAssertFalse(ListViewFilters.hidesTasks(MyTasksPreferences(filterPriority: [0, 1, 2, 3])),
                       "every priority hides nothing")
        XCTAssertFalse(ListViewFilters.hidesTasks(MyTasksPreferences(sortBy: "priority")),
                       "the sort hides nothing")
        XCTAssertTrue(ListViewFilters.hidesTasks(MyTasksPreferences(filterPriority: [3])))
        XCTAssertTrue(ListViewFilters.hidesTasks(MyTasksPreferences(filterDueDate: "today")))
        XCTAssertTrue(ListViewFilters.hidesTasks(MyTasksPreferences(filterAssignee: ["me"])))
        XCTAssertTrue(ListViewFilters.hidesTasks(MyTasksPreferences(filterCompletion: "incomplete")))
    }

    /// VoiceOver hears "Filtered" (core key `filter.button.active`) only while a filter is on.
    func testADEV740_filteredAccessibilityValue() {
        XCTAssertEqual(ListViewFilters.accessibilityValue(filtered: true),
                       NSLocalizedString("filter.button.active", comment: ""))
        XCTAssertNotEqual(ListViewFilters.accessibilityValue(filtered: true), "filter.button.active",
                          "the key is in Localizable.strings")
        XCTAssertEqual(ListViewFilters.accessibilityValue(filtered: false), "")
    }

    func testADEV702_inListsOffersOtherRealListsAndLabelsByName() {
        var label = TaskList(id: "label", name: "urgent"); label.listType = "label"
        var status = TaskList(id: "status", name: "Doing"); status.listType = "status"
        var saved = TaskList(id: "saved", name: "Saved"); saved.isVirtual = true
        let lists = [boardList(), TaskList(id: "home", name: "Home"), label, status, saved]
        let choices = ListViewFilters.inListChoices(lists, for: "board")
        XCTAssertEqual(choices.map(\.name), ["Home", "urgent"])
        XCTAssertEqual(choices.map(\.value), ["list:home", "list:label"])
    }
}
