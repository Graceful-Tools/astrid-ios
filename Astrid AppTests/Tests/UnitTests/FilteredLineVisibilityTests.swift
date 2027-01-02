//  FilteredLineVisibilityTests.swift
//  ADEV-1740: the "Filtered" line can be hidden. It comes back when a filter is added or changed, and
//  for a moment after a refresh.

import XCTest
@testable import Astrid_App

@MainActor
final class FilteredLineVisibilityTests: XCTestCase {
    private typealias Place = FilteredLineVisibility.Place
    private let suite = "FilteredLineVisibilityTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func visibility(peek: Duration = .milliseconds(20)) -> FilteredLineVisibility {
        FilteredLineVisibility(defaults: defaults, peekDuration: peek)
    }

    private func list(_ id: String = "l1", _ change: (inout TaskList) -> Void = { $0.filterPriority = "3" }) -> Place {
        var list = TaskList(id: id, name: "Work")
        change(&list)
        return .list(list)
    }

    func test_adev1740_hideIsForOneListAndIsKept() {
        let visibility = visibility()
        XCTAssertTrue(visibility.shows(list()))
        visibility.hide(list())
        XCTAssertFalse(visibility.shows(list()))
        XCTAssertTrue(visibility.shows(list("l2")), "another list")
        XCTAssertTrue(visibility.shows(.project("l1", view: MyTasksPreferences(filterPriority: [3]).asList)), "a project")
        XCTAssertFalse(self.visibility().shows(list()), "forgotten on the next launch")
    }

    func test_adev1740_anAddedOrChangedFilterBringsItBack() {
        let visibility = visibility()
        visibility.hide(list { $0.filterPriority = "3"; $0.filterDueDate = "today" })
        XCTAssertTrue(visibility.shows(list { $0.filterPriority = "2"; $0.filterDueDate = "today" }), "changed")
        XCTAssertTrue(visibility.shows(list { $0.filterPriority = "3"; $0.filterDueDate = "today"; $0.filterRepeating = "weekly" }),
                      "added")
        XCTAssertTrue(visibility.shows(list {
            $0.filterPriority = "3"; $0.filterDueDate = "today"; $0.otherFilters = ["filterNew": "x"]
        }), "one this build has no property for")
        XCTAssertFalse(visibility.shows(list { $0.filterPriority = "3" }), "one taken off is nothing new")
        XCTAssertFalse(visibility.shows(list { $0.filterPriority = "3"; $0.filterDueDate = "today"; $0.sortBy = "when" }),
                       "a sort is not a filter")
    }

    func test_adev1740_myTasksNoticesASecondPriority() {
        let visibility = visibility()
        visibility.hide(.myTasks(MyTasksPreferences(filterPriority: [3])))
        XCTAssertFalse(visibility.shows(.myTasks(MyTasksPreferences(filterPriority: [3]))))
        XCTAssertTrue(visibility.shows(.myTasks(MyTasksPreferences(filterPriority: [3, 2]))))
    }

    func test_adev1740_aRefreshShowsItForAMoment() async {
        let visibility = visibility()
        visibility.hide(list())
        visibility.peek()
        XCTAssertTrue(visibility.shows(list()))
        for _ in 0..<500 where visibility.isPeeking { try? await _Concurrency.Task.sleep(for: .milliseconds(2)) }
        XCTAssertFalse(visibility.shows(list()), "it stayed")
    }

    func test_adev1740_hideEndsTheMoment() {
        let visibility = visibility(peek: .seconds(60))
        visibility.hide(list())
        visibility.peek()
        visibility.hide(list())
        XCTAssertFalse(visibility.shows(list()))
    }
}
