//  PublicListsFlagAndCollapseTests.swift
//  ADEV-890: the server's `public_lists` flag (web ADEV-884) turns the public sidebar sections and
//  the public browser off, and the two public sections hide and show like a project section
//  (astrid-core CONTRACTS.md D79, ADEV-885).

import XCTest
@testable import Astrid_App

@MainActor
final class PublicListsFlagAndCollapseTests: XCTestCase {
    private let suite = "PublicListsFlagAndCollapseTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func lists() -> [TaskList] {
        [TestHelpers.createTestList(id: "a"), TestHelpers.createTestList(id: "b")]
    }

    // MARK: The flag

    func testTheFlagIsTheServersPublicListsKey_ADEV890() {
        XCTAssertEqual(AstridFeature.publicLists.rawValue, "public_lists")
    }

    /// A missing key means ON, as on the server: an older server, or a cache from before the flag,
    /// must not take public lists away from everyone.
    func testAMissingFlagMeansOn_ADEV890() {
        let snapshot = FeatureFlagSnapshot(version: 0, features: [:], updatedAt: .distantPast)
        XCTAssertTrue(snapshot.isEnabled(.publicLists))
    }

    func testFlagOnOffersThePublicLists_ADEV890() {
        let snapshot = FeatureFlagSnapshot(version: 1, features: ["public_lists": true], updatedAt: Date())
        XCTAssertTrue(snapshot.isEnabled(.publicLists))
        XCTAssertEqual(PublicListSections.offered(lists(), enabled: snapshot.isEnabled(.publicLists)).count, 2)
    }

    func testFlagOffOffersNoPublicLists_ADEV890() {
        let snapshot = FeatureFlagSnapshot(version: 1, features: ["public_lists": false], updatedAt: Date())
        XCTAssertFalse(snapshot.isEnabled(.publicLists))
        XCTAssertTrue(PublicListSections.offered(lists(), enabled: snapshot.isEnabled(.publicLists)).isEmpty)
    }

    // MARK: Hide / show (D79)

    func testBothSectionsStartShown_ADEV890() {
        let collapse = SidebarSectionCollapse(defaults: defaults)
        for section in SidebarSectionCollapse.Section.allCases {
            XCTAssertFalse(collapse.isHidden(section))
            XCTAssertEqual(collapse.visibleRows(lists(), in: section).count, 2)
        }
    }

    func testHidingASectionHidesItsRowsOnly_ADEV890() {
        let collapse = SidebarSectionCollapse(defaults: defaults)
        collapse.toggle(.publicSharedLists)
        XCTAssertTrue(collapse.visibleRows(lists(), in: .publicSharedLists).isEmpty)
        XCTAssertEqual(collapse.visibleRows(lists(), in: .publicLists).count, 2)
    }

    /// Per device, one flag per section, under D79's key; showing clears it.
    func testHiddenPersistsAcrossRelaunchUnderTheSharedKey_ADEV890() {
        SidebarSectionCollapse(defaults: defaults).toggle(.publicLists)
        XCTAssertTrue(defaults.bool(forKey: "astrid.sidebarSectionHidden.publicLists"))
        XCTAssertTrue(SidebarSectionCollapse(defaults: defaults).isHidden(.publicLists))

        SidebarSectionCollapse(defaults: defaults).toggle(.publicLists)
        XCTAssertNil(defaults.object(forKey: "astrid.sidebarSectionHidden.publicLists"))
        XCTAssertFalse(SidebarSectionCollapse(defaults: defaults).isHidden(.publicLists))
    }

    func testTheToggleNamesTheActionAndTheSection_ADEV890() {
        let collapse = SidebarSectionCollapse(defaults: defaults)
        let title = NSLocalizedString("navigation.public_shared_lists", comment: "")
        XCTAssertEqual(collapse.toggleLabel(for: .publicSharedLists),
                       String(format: NSLocalizedString("sidebar.section.hide", comment: ""), title))
        XCTAssertEqual(collapse.toggleValue(for: .publicSharedLists),
                       NSLocalizedString("sidebar.section.expanded", comment: ""))
        collapse.toggle(.publicSharedLists)
        XCTAssertEqual(collapse.toggleLabel(for: .publicSharedLists),
                       String(format: NSLocalizedString("sidebar.section.show", comment: ""), title))
        XCTAssertEqual(collapse.toggleValue(for: .publicSharedLists),
                       NSLocalizedString("sidebar.section.collapsed", comment: ""))
    }

    /// ADEV-940 (reopened): Favorites and Lists hide and show like a project, remembered per device.
    func testFavoritesAndListsCollapseLikeProjects_ADEV940() {
        let collapse = SidebarSectionCollapse(defaults: defaults)
        XCTAssertEqual(SidebarSectionCollapse.Section.favorites.title,
                       NSLocalizedString("navigation.favorites", comment: ""))
        XCTAssertEqual(SidebarSectionCollapse.Section.lists.title,
                       NSLocalizedString("navigation.lists", comment: ""))

        collapse.toggle(.lists)
        XCTAssertTrue(collapse.visibleRows(lists(), in: .lists).isEmpty)
        XCTAssertEqual(collapse.visibleRows(lists(), in: .favorites).count, 2)
        XCTAssertTrue(defaults.bool(forKey: "astrid.sidebarSectionHidden.lists"))
        XCTAssertTrue(SidebarSectionCollapse(defaults: defaults).isHidden(.lists))

        collapse.toggle(.favorites)
        XCTAssertTrue(SidebarSectionCollapse(defaults: defaults).isHidden(.favorites))
        XCTAssertEqual(collapse.toggleLabel(for: .favorites),
                       String(format: NSLocalizedString("sidebar.section.show", comment: ""),
                              NSLocalizedString("navigation.favorites", comment: "")))
    }
}
