//  FilteredLineRuleTests.swift
//  ADEV-1708: the "Filtered" line's words over a list, a project and My Tasks, and its Clear, which
//  leaves the sort alone. Which filters it names is the core's (package `FilteredLineTests`).

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class FilteredLineRuleTests: XCTestCase {
    private let projects = [Project(id: "p", name: "P", customStates: [ProjectCustomState(role: "custom-qa", name: "QA")])]

    private func list(_ change: (inout TaskList) -> Void = { _ in }) -> TaskList {
        var list = TaskList(id: "l1", name: "Work", projectId: "p")
        change(&list)
        return list
    }

    private func line(_ list: TaskList, onBoard: Bool = false, lists: [TaskList] = []) -> FilteredLine? {
        FilteredLineRule.list(list, onBoard: onBoard, lists: lists, projects: projects)
    }

    // MARK: - Words

    func test_adev1708_noLineWithoutAFilter() {
        XCTAssertNil(line(list()))
        XCTAssertNil(line(list { $0.sortBy = "priority"; $0.filterPriority = "all"; $0.filterInLists = "dont_filter" }))
        XCTAssertNil(FilteredLineRule.myTasks(MyTasksPreferences(sortBy: "priority"), lists: []))
    }

    func test_adev1708_oneTwoAndMoreFilters() throws {
        let one = try XCTUnwrap(line(list { $0.filterPriority = "3" }))
        XCTAssertEqual(one.label, "Filtered:")
        XCTAssertEqual(one.words, "Highest priority")
        XCTAssertEqual(one.sentence, "Filters are on: Highest priority.")
        XCTAssertEqual(one.clear?.title, "Clear")
        XCTAssertEqual(one.clear?.sentence, "Clear filters")

        let two = try XCTUnwrap(line(list { $0.filterPriority = "3"; $0.filterAssignee = "current_user" }))
        XCTAssertEqual(two.filters.count, 2)
        for name in two.filters.map(\.words) { XCTAssertTrue(two.words.contains(name) && two.sentence.contains(name)) }
        XCTAssertTrue(two.words.contains("Assigned to me"), two.words)

        let more = try XCTUnwrap(line(list {
            $0.filterPriority = "3"; $0.filterAssignee = "current_user"; $0.filterDueDate = "today"; $0.filterRepeating = "weekly"
        }))
        XCTAssertTrue(more.words.hasSuffix("more"), more.words)
        XCTAssertFalse(more.words.contains("%") || more.sentence.contains("%"), more.sentence)
    }

    func test_adev1708_aPersonAListAndBoardStatesAreNamed() throws {
        let ada = User(id: "ada", email: "ada@example.com", name: "Ada", image: nil, isPending: false)
        let member = ListMember(id: "m", listId: "l1", userId: "ada", role: "member", createdAt: nil, updatedAt: nil, user: ada)
        let person = try XCTUnwrap(line(list { $0.filterAssignee = "ada"; $0.listMembers = [member] }))
        XCTAssertEqual(person.words, "Assigned to Ada")
        let also = try XCTUnwrap(line(list { $0.filterInLists = "list:home" }, lists: [TaskList(id: "home", name: "Home")]))
        XCTAssertTrue(also.words.contains("Home"), also.words)
        let states = try XCTUnwrap(line(list { $0.filterHiddenStatuses = "waiting" }))
        XCTAssertTrue(states.words.contains("5") && states.words.contains("6"), states.words)
    }

    /// The board decides completion itself, so there the line does not speak of it.
    func test_adev1708_theBoardDoesNotNameCompletion() {
        let all = list { $0.filterCompletion = "all" }
        XCTAssertNotNil(line(all))
        XCTAssertNil(line(all, onBoard: true))
    }

    /// Every pick of every row, as a list, has words: no key reaches the screen.
    func test_adev1708_everyPickHasItsWords() throws {
        var named = 0
        let rows = ListSortFilterChoices.listRows(list(), lists: [], projects: projects, people: [], policyStated: false)
        for row in rows where row.field != .sortBy {
            for choice in ListSortFilterChoices.choices(row.field, in: rows) {
                guard let line = line(list().applying([row.field: choice.value])) else { continue }
                named += 1
                XCTAssertFalse(line.words.isEmpty || line.words.contains("filter.") || line.words.contains("filtered.")
                               || line.words.contains("%"), "\(row.field.rawValue)=\(choice.value): \(line.words)")
            }
        }
        XCTAssertGreaterThan(named, 15)
    }

    // MARK: - Clear

    func test_adev1708_myTasksNamesEveryPriorityAndClearKeepsTheSort() throws {
        let saved = MyTasksPreferences(filterPriority: [3, 2], filterDueDate: "today", sortBy: "priority")
        let line = try XCTUnwrap(FilteredLineRule.myTasks(saved, lists: []))
        XCTAssertEqual(line.filters.count, 3, line.sentence)
        let cleared = saved.applying(try XCTUnwrap(line.clear).action.patch)
        XCTAssertNil(FilteredLineRule.myTasks(cleared, lists: []))
        XCTAssertEqual(cleared.sortBy, "priority")
    }

    func test_adev1708_aListsClearKeepsTheSort() throws {
        let filtered = list { $0.filterPriority = "3"; $0.filterHiddenStatuses = "waiting"; $0.sortBy = "when" }
        let clear = try XCTUnwrap(line(filtered)?.clear)
        let cleared = filtered.applying(clear.action.patch)
        XCTAssertNil(line(cleared))
        XCTAssertEqual(cleared.sortBy, "when")
    }

    /// Clear in a list's form: the filter still being saved goes, the sort still being saved stays.
    func test_adev1708_theFormsClearKeepsAPendingSort() async {
        var sent: [[String: Any]] = [], clears = 0
        let editor = ListViewEditor(save: { [self] _, updates in sent.append(updates); return list() },
                                    clear: { [self] _ in clears += 1; return list() })
        editor.write([.sortBy: "priority", .filterPriority: "3"], listId: "l1")
        editor.clearFilters(listId: "l1")
        XCTAssertEqual(Array(editor.pending.keys), [.sortBy])
        for _ in 0..<500 where !(editor.pending.isEmpty && clears == 1) {
            try? await _Concurrency.Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(clears, 1)
        XCTAssertEqual(sent.last as? [String: String], ["sortBy": "priority"])
    }
}
