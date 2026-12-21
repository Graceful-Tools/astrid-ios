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

    /// The sidebar both apps draw, from astrid-core's `sidebar` rule (ADEV-1047).
    private func sidebar(_ lists: [TaskList], viewerId: String? = "me", myTasksBadge: Int = 0) -> SidebarSections {
        SidebarSections.make(.init(lists: lists, publicLists: [], publicListsEnabled: true,
                                   viewerId: viewerId, myTasksBadge: myTasksBadge))
    }

    func testFavoritesFollowTheOrderThePersonSetNotTheirNames_ADEV60() {
        let lists = [favorite("a", order: 2), favorite("b", order: 0), favorite("c", order: nil), favorite("d", order: 1)]
        XCTAssertEqual(sidebar(lists).favorites.map(\.id), ["b", "d", "a", "c"])
    }

    func testOnlyFavoriteDomainListsAreFavorites_ADEV60() {
        var notFavorite = TestHelpers.createTestList(id: "x", name: "x")
        notFavorite.isFavorite = false
        var status = favorite("s", order: 0)
        status.listType = "status"
        XCTAssertEqual(sidebar([notFavorite, status, favorite("f", order: 0)]).favorites.map(\.id), ["f"])
    }

    // MARK: - ADEV-1047: every section from the core's one answer

    /// The sections top to bottom are the core's, not the order a view happens to list them in.
    func testSectionsComeInTheCoresOrder_ADEV1047() {
        XCTAssertEqual(sidebar([]).order, [.myTasks, .favorites, .projects, .lists, .publicSharedLists, .publicLists])
    }

    /// Lists keeps a public list the reader owns and drops one they do not manage (web's rule,
    /// D80 §4); with no reader, nothing is dropped.
    func testListsDropAPublicListTheReaderDoesNotManage_ADEV1047() {
        var mine = regular("mine", name: "Mine"); mine.privacy = .PUBLIC; mine.ownerId = "me"
        var theirs = regular("theirs", name: "Theirs"); theirs.privacy = .PUBLIC; theirs.ownerId = "other"
        var administered = regular("club", name: "Club"); administered.privacy = .PUBLIC; administered.ownerId = "other"
        administered.listMembers = [ListMember(id: "m", listId: "club", userId: "me", role: "admin",
                                               createdAt: nil, updatedAt: nil, user: nil)]
        let lists = [mine, theirs, administered, regular("plain", name: "Plain")]
        XCTAssertEqual(sidebar(lists).lists.map(\.id), ["club", "mine", "plain"])
        XCTAssertEqual(sidebar(lists, viewerId: nil).lists.map(\.id), ["club", "mine", "plain", "theirs"])
    }

    /// My Tasks' badge is placed by the core's answer, as every other entry's is (D80 §5).
    func testMyTasksBadgeIsTheAnswersNumber_ADEV1047() {
        XCTAssertEqual(sidebar([], myTasksBadge: 4).myTasksBadge, 4)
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
        XCTAssertEqual(sidebar(lists).lists.map(\.name), ["astrid", "Books", "groceries", "Work"])
    }

    /// Favorites and non-domain lists are not regular lists.
    func testRegularListsLeaveOutFavoritesAndNonDomainLists_ADEV1036() {
        var status = regular("s", name: "Status")
        status.listType = "status"
        let lists = [regular("f", name: "A favorite", favorite: true), status,
                     regular("n", name: "Not a favorite", favorite: false), regular("u", name: "Unset")]
        XCTAssertEqual(sidebar(lists).lists.map(\.id), ["n", "u"])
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
