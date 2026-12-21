//  PublicListSectionsTests.swift
//  Regression guard for Task dfb037c7 — "[mac] move public lists below user lists and allow the
//  user to view the tasks on the public lists. See iOS and web."
//
//  Mac had no public lists in the sidebar at all — they lived only behind a sheet — so there was
//  nothing to move below anything. The sections have to be ADDED, matching iOS.
//
//  The split is not cosmetic, which is why it belongs in one tested place rather than being
//  written a third time (iOS has it inline today):
//
//    - "Public & Shared" — collaborative lists, the ones you can contribute to
//    - "Public Lists"    — copy-only, which you may read and copy but not write
//
//  Getting that backwards would offer someone a write affordance on a list they cannot write to,
//  or hide a collaborative list among the read-only ones.

import XCTest
@testable import Astrid_App

final class PublicListSectionsTests: XCTestCase {

    private func list(_ id: String, type: String?) -> TaskList {
        var l = TaskList(id: id, name: "L\(id)", privacy: .PUBLIC)
        l.publicListType = type
        return l
    }

    // MARK: - Which bucket

    func testCollaborativeListsAreTheSharedSection() {
        let lists = [list("1", type: "collaborative"), list("2", type: "copy_only")]
        XCTAssertEqual(PublicListSections.collaborative(lists).map(\.id), ["1"])
    }

    func testCopyOnlyListsAreTheBrowseSection() {
        let lists = [list("1", type: "collaborative"), list("2", type: "copy_only")]
        XCTAssertEqual(PublicListSections.browsable(lists).map(\.id), ["2"])
    }

    /// A list with NO type is browse-only. Defaulting the other way would offer a write affordance
    /// on a list nobody said was collaborative — the unsafe direction of the two.
    func testAnUntypedListIsBrowseOnly() {
        let lists = [list("1", type: nil)]
        XCTAssertTrue(PublicListSections.collaborative(lists).isEmpty)
        XCTAssertEqual(PublicListSections.browsable(lists).map(\.id), ["1"])
    }

    /// An unrecognised type from a newer server is also browse-only, for the same reason.
    func testAnUnknownTypeIsBrowseOnly() {
        let lists = [list("1", type: "some_future_type")]
        XCTAssertTrue(PublicListSections.collaborative(lists).isEmpty)
        XCTAssertEqual(PublicListSections.browsable(lists).map(\.id), ["1"])
    }

    /// Every list lands in exactly one bucket — none dropped, none duplicated.
    func testEveryListIsInExactlyOneSection() {
        let lists = [list("1", type: "collaborative"), list("2", type: "copy_only"),
                     list("3", type: nil), list("4", type: "collaborative")]
        let ids = (PublicListSections.collaborative(lists) + PublicListSections.browsable(lists))
            .map(\.id).sorted()
        XCTAssertEqual(ids, ["1", "2", "3", "4"])
    }

    // MARK: - The sidebar cap, from astrid-core's `sidebar` (ADEV-1047)

    private func sidebar(_ publicLists: [TaskList], viewerId: String? = "me") -> SidebarSections {
        SidebarSections.make(.init(lists: [], publicLists: publicLists, publicListsEnabled: true,
                                   viewerId: viewerId, myTasksBadge: 0))
    }

    /// Two rows per section, with the rest behind "see all". Without a cap someone else's lists
    /// swamp the sidebar that is meant to be about YOUR lists.
    func testEachSectionShowsAtMostTwoRows_ADEV1047() throws {
        let many = (1...5).map { list("\($0)", type: "collaborative") }
        let section = try XCTUnwrap(sidebar(many).publicSharedLists)
        XCTAssertEqual(section.lists.map(\.id), ["1", "2"])
        XCTAssertTrue(section.seeAll)
    }

    func testASmallSectionShowsEverythingAndOffersNoMore_ADEV1047() throws {
        let few = [list("1", type: "copy_only"), list("2", type: nil)]
        let section = try XCTUnwrap(sidebar(few).publicLists)
        XCTAssertEqual(section.lists.map(\.id), ["1", "2"])
        XCTAssertFalse(section.seeAll, "exactly two is not 'more'")
        XCTAssertNil(sidebar(few).publicSharedLists)
    }

    func testAnEmptySectionIsNotShownAtAll_ADEV1047() {
        XCTAssertNil(sidebar([]).publicSharedLists)
        XCTAssertNil(sidebar([]).publicLists)
    }

    /// The reader's own public list is in Lists, so a public section does not offer it again; and
    /// nothing public is offered while the reader is unknown or the flag is off.
    func testAPublicSectionSkipsWhatTheReaderOwns_ADEV1047() throws {
        var mine = list("mine", type: "collaborative")
        mine.ownerId = "me"
        let lists = [mine, list("a", type: "collaborative")]
        XCTAssertEqual(try XCTUnwrap(sidebar(lists).publicSharedLists).lists.map(\.id), ["a"])
        XCTAssertNil(sidebar(lists, viewerId: nil).publicSharedLists)
        let off = SidebarSections.make(.init(lists: [], publicLists: lists, publicListsEnabled: false,
                                             viewerId: "me", myTasksBadge: 0))
        XCTAssertNil(off.publicSharedLists)
    }

    // MARK: - One list at a time (ADEV-1038)

    /// The public list browser decides per row whether to offer "View & Add" or "Copy". It used to
    /// compare `publicListType` itself; it asks the same rule the sidebar sections use, and the
    /// per-row answer always agrees with the section the list lands in.
    func testADEV1038_perListRuleAgreesWithTheSections() {
        let lists = [list("1", type: "collaborative"), list("2", type: "copy_only"),
                     list("3", type: nil), list("4", type: "some_future_type")]
        XCTAssertEqual(lists.filter(PublicListSections.isCollaborative).map(\.id),
                       PublicListSections.collaborative(lists).map(\.id))
        XCTAssertTrue(PublicListSections.isCollaborative(lists[0]))
        XCTAssertFalse(PublicListSections.isCollaborative(lists[1]))
        XCTAssertFalse(PublicListSections.isCollaborative(lists[2]), "untyped is browse-only")
        XCTAssertFalse(PublicListSections.isCollaborative(lists[3]), "unknown type is browse-only")
    }

    // MARK: - Both platforms ask the same rule

    func testDomainListPredicateTreatsStatusRowsAsNonLists() {
        var status = TaskList(id: "status", name: "Ready")
        status.listType = "status"
        XCTAssertFalse(status.isDomainList)
        XCTAssertTrue(status.isStatusList)

        var regular = TaskList(id: "regular", name: "Inbox")
        regular.listType = "regular"
        XCTAssertTrue(regular.isDomainList)
        XCTAssertFalse(regular.isStatusList)
    }
}
