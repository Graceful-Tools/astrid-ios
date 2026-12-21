//  SidebarListPresentationTests.swift
//  ADEV-60 design review: Favorites in the person's order on iPhone, iPad and Mac alike.

import XCTest
@testable import Astrid_App

final class SidebarListPresentationTests: XCTestCase {

    private func favorite(_ id: String, order: Int?) -> TaskList {
        var list = TestHelpers.createTestList(id: id, name: id)
        list.isFavorite = true
        list.favoriteOrder = order
        list.listType = "regular"
        return list
    }

    func testFavoritesFollowTheOrderThePersonSetNotTheirNames_ADEV60() {
        let lists = [favorite("a", order: 2), favorite("b", order: 0), favorite("c", order: nil), favorite("d", order: 1)]
        XCTAssertEqual(SidebarFavorites.ordered(lists).map(\.id), ["b", "d", "a", "c"])
    }

    func testOnlyFavoriteDomainListsAreFavorites_ADEV60() {
        var notFavorite = TestHelpers.createTestList(id: "x", name: "x")
        notFavorite.isFavorite = false
        var status = favorite("s", order: 0)
        status.listType = "status"
        XCTAssertEqual(SidebarFavorites.ordered([notFavorite, status, favorite("f", order: 0)]).map(\.id), ["f"])
    }

    // MARK: - ADEV-1036: one order and one My Tasks badge on iOS and Mac

    private func regular(_ id: String, name: String, favorite: Bool? = nil) -> TaskList {
        var list = TestHelpers.createTestList(id: id, name: name)
        list.isFavorite = favorite
        list.listType = "regular"
        return list
    }

    /// The Mac kept the cache's order; iOS sorts A–Z, ignoring case. iOS wins, through one helper.
    func testRegularListsSortAToZIgnoringCaseWhateverTheCacheOrder_ADEV1036() {
        let lists = [regular("1", name: "groceries"), regular("2", name: "Work"),
                     regular("3", name: "astrid"), regular("4", name: "Books")]
        XCTAssertEqual(SidebarRegularLists.ordered(lists).map(\.name), ["astrid", "Books", "groceries", "Work"])
    }

    /// Favorites and non-domain lists are not regular lists.
    func testRegularListsLeaveOutFavoritesAndNonDomainLists_ADEV1036() {
        var status = regular("s", name: "Status")
        status.listType = "status"
        let lists = [regular("f", name: "A favorite", favorite: true), status,
                     regular("n", name: "Not a favorite", favorite: false), regular("u", name: "Unset")]
        XCTAssertEqual(SidebarRegularLists.ordered(lists).map(\.id), ["n", "u"])
    }

    /// My Tasks' badge is what its rows keep, asked of astrid-core — the Mac's source. iOS counted
    /// every open task assigned to you in Swift, so a My Tasks filter changed the rows, not the badge.
    @MainActor
    func testMyTasksBadgeIsTheCoresCountByMyTasksFilters_ADEV1036() async throws {
        var high = Task(id: "high", title: "high", completed: false)
        high.priority = .high; high.assigneeId = "me"; high.listIds = []
        var low = Task(id: "low", title: "low", completed: false)
        low.priority = .low; low.assigneeId = "me"; low.listIds = []
        var theirs = Task(id: "theirs", title: "theirs", completed: false)
        theirs.priority = .high; theirs.assigneeId = "you"; theirs.listIds = []
        let session = try CoreSearchFixture.session(seeding: [high, low, theirs])

        var prefs = MyTasksPreferences()
        prefs.filterPriority = [3]
        let filtered = await ListTaskCount.myTasksCount(myTasks: prefs, userId: "me", session: session)
        XCTAssertEqual(filtered, 1, "the badge follows My Tasks' own filters, as its rows do")

        let unfiltered = await ListTaskCount.myTasksCount(myTasks: MyTasksPreferences(), userId: "me", session: session)
        XCTAssertEqual(unfiltered, 2)
    }
}
