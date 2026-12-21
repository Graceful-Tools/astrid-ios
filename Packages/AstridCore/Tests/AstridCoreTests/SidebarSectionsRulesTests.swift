import AstridCore
import XCTest

/// ADEV-1047: every sidebar section — the order top to bottom, Favorites, Lists, the two public
/// sections with their cap of 2, and My Tasks' badge — is astrid-core's `sidebar` rule (core
/// ADEV-1042, D80), not a Swift sort and `prefix(2)`. Cases from the core-owned fixture
/// `contracts/fixtures/sidebar-projects.json`, asked through the pinned binary.
final class SidebarSectionsRulesTests: XCTestCase {

    private func publicList(_ id: String, owner: String) -> SidebarListInput {
        SidebarListInput(id: id, name: id.uppercased(), projectId: nil, listType: nil,
                         privacy: "PUBLIC", ownerId: owner)
    }

    /// Fixture `order/the-sections-top-to-bottom-are-named-on-the-wire`.
    func testSectionOrderFavoritesAndListsComeFromCore_adev1047() throws {
        let lists = [
            SidebarListInput(id: "web", name: "Web", projectId: "astrid", listType: nil),
            SidebarListInput(id: "api", name: "api", projectId: "astrid", listType: nil),
            SidebarListInput(id: "starred", name: "Roadmap", projectId: "astrid", listType: nil,
                             isFavorite: true, favoriteOrder: 0),
            SidebarListInput(id: "doing", name: "Doing", projectId: "astrid", listType: "status"),
            SidebarListInput(id: "bug", name: "Bug", projectId: "astrid", listType: "label"),
            SidebarListInput(id: "garden", name: "Garden", projectId: "home", listType: nil),
            SidebarListInput(id: "secret", name: "Elsewhere", projectId: "unseen", listType: nil),
            SidebarListInput(id: "groceries", name: "Groceries", projectId: nil, listType: nil),
        ]

        let sidebar = try XCTUnwrap(CoreRules.sidebarSections(lists: lists, projects: nil))

        XCTAssertEqual(sidebar.order, ["myTasks", "favorites", "projects", "lists",
                                       "publicSharedLists", "publicLists"])
        XCTAssertEqual(sidebar.favoriteIds, ["starred"])
        XCTAssertEqual(sidebar.listIds, ["api", "secret", "garden", "groceries", "web"])
        XCTAssertNil(sidebar.projects)
        XCTAssertNil(sidebar.publicSharedLists)
        XCTAssertNil(sidebar.publicLists)
    }

    /// Fixture `public/each-public-section-shows-two-and-says-there-are-more-adev-1042`.
    func testEachPublicSectionShowsTwoAndSaysThereAreMore_adev1047() throws {
        let shared = [publicList("a", owner: "other"), publicList("mine", owner: "me"),
                      publicList("b", owner: "other"), publicList("c", owner: "other")]
        let suggested = [publicList("s1", owner: "other"), publicList("s2", owner: "other")]

        let sidebar = try XCTUnwrap(CoreRules.sidebarSections(
            lists: [], projects: nil, viewerId: "me",
            publicSharedLists: shared, publicLists: suggested))

        let collaborative = try XCTUnwrap(sidebar.publicSharedLists)
        XCTAssertEqual(collaborative.listIds, ["a", "b"], "capped at 2; the reader's own is not offered")
        XCTAssertEqual(collaborative.total, 3)
        XCTAssertTrue(collaborative.seeAll)
        let browsable = try XCTUnwrap(sidebar.publicLists)
        XCTAssertEqual(browsable.listIds, ["s1", "s2"])
        XCTAssertEqual(browsable.total, 2)
        XCTAssertFalse(browsable.seeAll, "exactly two is not 'see all'")
    }

    /// Fixture `public/lists-keep-a-public-list-only-when-the-reader-manages-it-adev-1042`.
    func testListsKeepAPublicListOnlyWhenTheReaderManagesIt_adev1047() throws {
        let lists = [publicList("mine", owner: "me"), publicList("theirs", owner: "other"),
                     SidebarListInput(id: "plain", name: "Plain", projectId: nil, listType: nil)]

        let known = try XCTUnwrap(CoreRules.sidebarSections(lists: lists, projects: nil, viewerId: "me"))
        let anonymous = try XCTUnwrap(CoreRules.sidebarSections(lists: lists, projects: nil))

        XCTAssertEqual(known.listIds, ["mine", "plain"])
        XCTAssertEqual(anonymous.listIds, ["mine", "plain", "theirs"])
        XCTAssertNil(known.publicSharedLists)
        XCTAssertNil(known.publicLists)
    }

    /// D80 §5: My Tasks takes its badge like any entry; absent when the caller has none.
    func testMyTasksTakesItsBadgeFromTheAnswer_adev1047() throws {
        let counted = try XCTUnwrap(CoreRules.sidebarSections(lists: [], projects: nil, myTasksBadge: 7))
        let uncounted = try XCTUnwrap(CoreRules.sidebarSections(lists: [], projects: nil))

        XCTAssertEqual(counted.myTasksBadge, 7)
        XCTAssertNil(uncounted.myTasksBadge)
    }

    /// A member with an admin seat manages the list, so it stays in Lists and is not offered.
    func testAnAdminMembershipKeepsAPublicListInLists_adev1047() throws {
        let administered = SidebarListInput(
            id: "club", name: "Club", projectId: nil, listType: nil, privacy: "PUBLIC", ownerId: "other",
            listMembers: [SidebarListMemberInput(userId: "me", role: "ADMIN")])

        let sidebar = try XCTUnwrap(CoreRules.sidebarSections(
            lists: [administered], projects: nil, viewerId: "me", publicSharedLists: [administered]))

        XCTAssertEqual(sidebar.listIds, ["club"])
        XCTAssertNil(sidebar.publicSharedLists)
    }
}
