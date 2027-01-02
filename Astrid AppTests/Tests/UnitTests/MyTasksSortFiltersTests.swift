//  MyTasksSortFiltersTests.swift
//  My Tasks offers the sort and filters a list does, in a list's rows (ADEV-1556): "doesn't have all
//  the same filter and sort as other lists".

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class MyTasksSortFiltersTests: XCTestCase {

    private func list(_ id: String, _ name: String) -> TaskList { TaskList(id: id, name: name) }

    private func rows(_ prefs: MyTasksPreferences = .init()) -> [ListSortFilterChoices.Row] {
        prefs.sortFilterRows(lists: [list("home", "Home")], people: [])
    }

    func testADEV1556_myTasksHasAListsRowsButWho() {
        let aLists = ListSortFilterChoices.listRows(
            list("work", "Work"), lists: [list("home", "Home")], projects: [], people: [], policyStated: false)
        XCTAssertFalse(aLists.isEmpty)
        // A list on no board has no columns to hide; My Tasks holds tasks from every board.
        let shared = aLists.map(\.field).filter { $0 != .filterAssignee && $0 != .filterHiddenStatuses }
        XCTAssertEqual(rows().map(\.field).filter { $0 != .filterHiddenStatuses && $0 != .includeAssigned }, shared)
        XCTAssertTrue(rows().contains { $0.field == .filterHiddenStatuses })
    }

    func testADEV1556_itsSortsAreAListsSorts() {
        let aLists = ListSortFilterChoices.choices(.sortBy, for: list("work", "Work"))
        XCTAssertEqual(ListSortFilterChoices.choices(.sortBy, in: rows()), aLists)
    }

    func testADEV1556_inListsNamesTheListsYouHave() {
        XCTAssertTrue(ListSortFilterChoices.choices(.filterInLists, in: rows())
            .contains { $0.value == "list:home" && $0.label == "Home" })
    }

    /// A row writes one field. The rest, a drag order included, stays as it was saved.
    func testADEV1556_aRowWritesOnlyItsOwnField() {
        let saved = MyTasksPreferences(filterPriority: [3], filterDueDate: "today", manualSortOrder: ["a", "b"])
        var expected = saved
        expected.filterRepeating = "weekly"
        XCTAssertEqual(saved.applying([.filterRepeating: "weekly"]), expected)
        XCTAssertEqual(saved.applying([.filterPriority: "0"]).filterPriority, [0], "Low is a priority, not none")
        XCTAssertEqual(saved.applying([.filterPriority: "all"]).filterPriority, [])
        XCTAssertEqual(saved.applying([.filterAssignee: "me"]), saved, "My Tasks has no Who")
    }

    /// Showing every column again says so: the account keeps a field that is not said.
    func testADEV1556_showingEveryColumnIsSaved() {
        let hidden = MyTasksPreferences(filterHiddenStatuses: "waiting")
        XCTAssertEqual(hidden.applying([.filterHiddenStatuses: nil]).filterHiddenStatuses, "")
    }

    func testADEV1556_eachNewFilterHidesTasksAndClearTurnsThemAllOff() throws {
        let filtered: [MyTasksPreferences] = [
            .init(filterAssignedBy: "current_user"), .init(filterHiddenStatuses: "waiting"),
            .init(filterRepeating: "weekly"), .init(filterInLists: "list:home"),
        ]
        for prefs in filtered {
            XCTAssertTrue(ListViewFilters.hidesTasks(prefs), "\(prefs)")
            let clear = try XCTUnwrap(FilteredLineRule.myTasks(prefs, lists: [])?.clear, "\(prefs)")
            XCTAssertFalse(ListViewFilters.hidesTasks(prefs.applying(clear.action.patch)), "\(prefs)")
        }
    }

    /// The account's own words for "nothing set" are not a filter, so an empty My Tasks is empty.
    func testADEV1556_theServersDefaultsAreNoFilter() {
        let defaults = MyTasksPreferences(filterAssignedBy: "all", filterHiddenStatuses: "",
                                          filterRepeating: "all", filterInLists: "dont_filter")
        XCTAssertFalse(ListViewFilters.hidesTasks(defaults))
        XCTAssertNil(ListRowsModel.Query(listId: ListRowsModel.myTasksId, myTasks: defaults).withoutFilters)
    }

    // MARK: - Assigned to me by others (ADEV-1744)

    /// Its row is under the date filter, in the app's languages, with the saved choice picked. A list
    /// and a project have none.
    func testADEV1744_myTasksOffersWhatOthersAssigned() throws {
        func picked(_ prefs: MyTasksPreferences) throws -> String {
            let row = try XCTUnwrap(rows(prefs).first { $0.field == .includeAssigned })
            XCTAssertNotEqual(row.title, row.titleKey, "not in Localizable.strings")
            guard case .single(let choices, _, let selected) = row.control else { XCTFail("not a picker"); return "" }
            XCTAssertEqual(choices.map(\.value), ["none", "recent", "all"])
            for choice in choices { XCTAssertNotEqual(choice.label, choice.titleKey, "not in Localizable.strings") }
            return selected
        }
        XCTAssertEqual(try picked(.init()), "none")
        XCTAssertEqual(try picked(.init(includeAssigned: "recent")), "recent")
        let fields = rows().map(\.field)
        XCTAssertEqual(fields.firstIndex(of: .includeAssigned), fields.firstIndex(of: .filterDueDate).map { $0 + 1 })
        let aLists = ListSortFilterChoices.listRows(list("work", "Work"), lists: [], projects: [], people: [], policyStated: false)
        XCTAssertFalse(aLists.contains { $0.field == .includeAssigned })
    }

    /// Set to Today and "recent", My Tasks shows the undated task an agent just handed back, and not
    /// the one you made yourself.
    func testADEV1744_todayStillShowsWhatAnAgentHandedBack() throws {
        func mine(_ id: String, assignedBy: String, at: Date = Date()) -> Task {
            var task = Task(id: id, title: id)
            task.creatorId = "me"
            task.assigneeId = "me"
            task.assignedBy = User(id: assignedBy, email: "\(assignedBy)@example.com", name: assignedBy, image: nil)
            task.assignedAt = at
            return task
        }
        let tasks = [mine("handedBack", assignedBy: "agent"), mine("own", assignedBy: "me"),
                     mine("lastWeek", assignedBy: "agent", at: Date().addingTimeInterval(-7 * 86_400))]
        func shown(_ include: String?) throws -> Set<String> {
            Set(try CoreRowsFixture.myTasks(tasks, userId: "me", preferences: .init(filterDueDate: "today", includeAssigned: include)))
        }
        XCTAssertEqual(try shown(nil), [])
        XCTAssertEqual(try shown("recent"), ["handedBack"])
        XCTAssertEqual(try shown("all"), ["handedBack", "lastWeek"])
    }

    /// It adds tasks, so it is no filter: nothing says "Filtered", a hidden line stays hidden, and
    /// Clear leaves it.
    func testADEV1744_itIsNotAFilter() throws {
        let on = MyTasksPreferences(includeAssigned: "recent")
        XCTAssertFalse(ListViewFilters.hidesTasks(on))
        XCTAssertNil(FilteredLineRule.myTasks(on, lists: []))
        let today = MyTasksPreferences(filterDueDate: "today", includeAssigned: "recent")
        XCTAssertEqual(FilteredLineRule.hidden(FilteredLineRule.view(of: today), remembered: ["filterDueDate=today"])?.hidden, true)
        let clear = try XCTUnwrap(FilteredLineRule.myTasks(today, lists: [])?.clear)
        XCTAssertEqual(today.applying(clear.action.patch).includeAssigned, "recent")
    }

    /// Read and written under the server's name, and left out of a write when never set.
    func testADEV1744_itIsSavedWithTheOtherPreferences() throws {
        let picked = MyTasksPreferences(filterDueDate: "today").applying([.includeAssigned: "all"])
        XCTAssertEqual(picked, MyTasksPreferences(filterDueDate: "today", includeAssigned: "all"))
        func json(_ prefs: MyTasksPreferences) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any])
        }
        XCTAssertEqual(try json(picked)["includeAssigned"] as? String, "all")
        XCTAssertNil(try json(.init())["includeAssigned"])
        let read = try JSONDecoder().decode(MyTasksPreferences.self, from: Data(#"{"includeAssigned":"recent"}"#.utf8))
        XCTAssertEqual(read.includeAssigned, "recent")
    }

    /// The names the server and the core read.
    func testADEV1556_wireFieldNames() throws {
        let prefs = MyTasksPreferences(filterAssignedBy: "a", filterHiddenStatuses: "b",
                                       filterRepeating: "c", filterInLists: "d")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any])
        XCTAssertEqual(json["filterAssignedBy"] as? String, "a")
        XCTAssertEqual(json["filterHiddenStatuses"] as? String, "b")
        XCTAssertEqual(json["filterRepeating"] as? String, "c")
        XCTAssertEqual(json["filterInLists"] as? String, "d")
    }
}
