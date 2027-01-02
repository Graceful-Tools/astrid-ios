//  FilteredLineVisibilityTests.swift
//  ADEV-1740: the "Filtered" line can be hidden. It comes back when a filter is added or changed, and
//  for a moment after a refresh. Which filters count is the core's (ADEV-1754, package
//  `FilteredLineTests`).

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

    /// A tap on the Hide of the line over `place`.
    private func hide(_ place: Place, in visibility: FilteredLineVisibility) throws {
        let line = try XCTUnwrap(FilteredLineRule.list(place.view, onBoard: false, lists: [], projects: []))
        XCTAssertFalse(line.hide.remember.isEmpty)
        visibility.hide(place, remember: line.hide.remember)
    }

    func test_adev1740_hideIsForOneListAndIsKept() throws {
        let visibility = visibility()
        XCTAssertTrue(visibility.shows(list()))
        try hide(list(), in: visibility)
        XCTAssertFalse(visibility.shows(list()))
        XCTAssertTrue(visibility.shows(list("l2")), "another list")
        XCTAssertTrue(visibility.shows(.project("l1", view: MyTasksPreferences(filterPriority: [3]).asList, isLoaded: true)), "a project")
        XCTAssertFalse(self.visibility().shows(list()), "forgotten on the next launch")
    }

    func test_adev1740_anAddedOrChangedFilterBringsItBack() throws {
        func afterHiding(_ now: (inout TaskList) -> Void) throws -> Bool {
            let visibility = visibility()
            try hide(list { $0.filterPriority = "3"; $0.filterDueDate = "today" }, in: visibility)
            return visibility.shows(list("l1", now))
        }
        XCTAssertTrue(try afterHiding { $0.filterPriority = "2"; $0.filterDueDate = "today" }, "changed")
        XCTAssertTrue(try afterHiding { $0.filterPriority = "3"; $0.filterDueDate = "today"; $0.filterRepeating = "weekly" }, "added")
        XCTAssertFalse(try afterHiding { $0.filterPriority = "3" }, "one taken off is nothing new")
        XCTAssertFalse(try afterHiding { $0.filterPriority = "3"; $0.filterDueDate = "today"; $0.sortBy = "when" },
                       "a sort is not a filter")
    }

    /// A filter taken off is forgotten, on this launch and the next, so adding it again is adding one.
    func test_adev1754_aFilterTakenOffAndAddedAgainBringsItBack() throws {
        let both = list { $0.filterPriority = "3"; $0.filterDueDate = "today" }
        let visibility = visibility()
        try hide(both, in: visibility)
        XCTAssertFalse(visibility.shows(list()), "one taken off")
        XCTAssertTrue(self.visibility().shows(both), "added again, after a launch")
        XCTAssertTrue(visibility.shows(both), "added again")

        try hide(both, in: visibility)
        _ = visibility.shows(list { _ in })
        XCTAssertTrue(visibility.shows(both), "all taken off, then added again")
    }

    /// Board states are remembered one by one: showing one of them again is nothing new to say.
    func test_adev1754_showingOneOfSeveralHiddenStatesLeavesItHidden() throws {
        let visibility = visibility()
        try hide(list { $0.filterHiddenStatuses = "waiting,doing" }, in: visibility)
        XCTAssertFalse(visibility.shows(list { $0.filterHiddenStatuses = "waiting" }))
        XCTAssertTrue(visibility.shows(list { $0.filterHiddenStatuses = "waiting,ready" }), "another state")
    }

    /// A project draws before its saved filters have come, and that is not taking them off.
    func test_adev1754_filtersNotReadYetAreNotForgotten() async throws {
        let saved = ProjectBoardRowsService.ProjectView().applying([.filterPriority: "3"])
        let rows = ProjectBoardRowsService { _ in
            ProjectBoardRowsService.Answer(projectId: "p", savedListIds: nil, rowListIds: [], candidateListIds: [],
                                           canAddRow: false, view: saved, fromCache: false)
        }
        func place() -> Place { .project("p", view: rows.savedView(projectId: "p", sortBy: nil), isLoaded: rows.isViewLoaded("p")) }
        visibility().hide(place(), remember: ["filterPriority=3"])
        let visibility = visibility()
        _ = visibility.shows(place())
        await rows.load(projectId: "p")
        XCTAssertEqual(place().view.filterPriority, "3")
        XCTAssertFalse(visibility.shows(place()), "opening the project brought the line back")
    }

    /// Nor does a refresh's moment keep a filter that was taken off during it.
    func test_adev1754_aFilterTakenOffDuringTheMomentIsForgotten() throws {
        let visibility = visibility(peek: .seconds(60))
        try hide(list { $0.filterPriority = "3"; $0.filterDueDate = "today" }, in: visibility)
        visibility.peek()
        XCTAssertTrue(visibility.shows(list()))
        XCTAssertTrue(self.visibility().shows(list { $0.filterPriority = "3"; $0.filterDueDate = "today" }))
    }

    func test_adev1740_myTasksNoticesASecondPriority() throws {
        let visibility = visibility()
        let highest = MyTasksPreferences(filterPriority: [3])
        visibility.hide(.myTasks(highest), remember: try XCTUnwrap(FilteredLineRule.myTasks(highest, lists: [])).hide.remember)
        XCTAssertFalse(visibility.shows(.myTasks(highest)))
        XCTAssertTrue(visibility.shows(.myTasks(MyTasksPreferences(filterPriority: [3, 2]))))
    }

    func test_adev1740_aRefreshShowsItForAMoment() async throws {
        let visibility = visibility()
        try hide(list(), in: visibility)
        visibility.peek()
        XCTAssertTrue(visibility.shows(list()))
        for _ in 0..<500 where visibility.isPeeking { try? await _Concurrency.Task.sleep(for: .milliseconds(2)) }
        XCTAssertFalse(visibility.shows(list()), "it stayed")
    }

    func test_adev1740_hideEndsTheMoment() throws {
        let visibility = visibility(peek: .seconds(60))
        try hide(list(), in: visibility)
        visibility.peek()
        try hide(list(), in: visibility)
        XCTAssertFalse(visibility.shows(list()))
    }
}
