import XCTest
import SwiftUI
@testable import Astrid_App

/// Pins the contract for which list memberships appear as chips on a
/// task row. Status lists must be filtered out so the regular list
/// stays visible inside TaskRowView's `prefix(2)` truncation.
final class TaskListChipsTests: XCTestCase {

    private func makeList(
        id: String,
        name: String,
        listType: String? = nil
    ) -> TaskList {
        var list = TaskList(id: id, name: name)
        list.privacy = .PRIVATE
        list.ownerId = "u-1"
        list.listType = listType
        return list
    }

    func test_nilLists_returnsEmpty() {
        XCTAssertEqual(chipListsForTaskRow(nil).count, 0)
    }

    func test_keepsRegularLists() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let inbox = makeList(id: "inbox", name: "Inbox") // legacy nil listType
        let result = chipListsForTaskRow([ios, inbox])
        XCTAssertEqual(result.map { $0.id }, ["ios", "inbox"])
    }

    /// Bug 2026-05-12 #3: task in a board-backed list carries a status
    /// list. `prefix(2)` was pushing the regular chip out of the visible
    /// set so the user saw "Ready / Doing" but not "My Project List".
    func test_dropsStatusLists_preservingRegularOrder() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let ready = makeList(id: "ready", name: "Ready", listType: "status")
        let doing = makeList(id: "doing", name: "Doing", listType: "status")
        let result = chipListsForTaskRow([ios, ready, doing])
        XCTAssertEqual(result.map { $0.id }, ["ios"])
    }

    // MARK: - hiddenListIds (context-aware chip filter)
    //
    // The list/board view that's *already* showing the task knows which
    // list-context the user is in. Surfacing that same list as a chip
    // is redundant noise. Same idea for the board column's status list:
    // the column header already says "Ready"/"Doing" — no need to label
    // each card.

    /// 2026-05-13: hide the chip for the list the user is currently
    /// viewing — there's no point telling them "this is in iOS To-do"
    /// when they're looking AT the iOS To-do list view.
    func test_hidesCurrentlyViewedListChip() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let groceries = makeList(id: "groc", name: "Groceries", listType: "regular")
        let result = chipListsForTaskRow([ios, groceries], hiddenListIds: ["ios"])
        XCTAssertEqual(result.map { $0.id }, ["groc"])
    }

    /// 2026-05-13: in board view, hide the chip for the column's
    /// status list (the column header already conveys that status).
    func test_hidesStatusListIdInBoardContext_evenIfNotMarkedAsStatusType() {
        // Defensive: even if listType isn't yet "status" (stale data),
        // an explicit hidden id still removes the chip.
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let doing = makeList(id: "doing", name: "Doing")
        let result = chipListsForTaskRow([ios, doing], hiddenListIds: ["doing"])
        XCTAssertEqual(result.map { $0.id }, ["ios"])
    }

    /// Hide BOTH the project's domain list (because the board itself
    /// implies the project) AND the column's status list. Result:
    /// only OTHER lists the task is shared into are shown — and in
    /// the common single-list-per-project case, no chips at all.
    func test_boardHidesDomainAndStatus_leavesOnlyForeignLists() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let doing = makeList(id: "doing", name: "Doing", listType: "status")
        let shared = makeList(id: "shared", name: "Shared with Alice", listType: "regular")
        let result = chipListsForTaskRow(
            [ios, doing, shared],
            hiddenListIds: ["ios", "doing"]
        )
        XCTAssertEqual(result.map { $0.id }, ["shared"])
    }

    /// Empty hiddenListIds — backwards-compatible behavior (existing
    /// callers that haven't been updated still work).
    func test_emptyHiddenListIds_matchesUnaryOverload() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let inbox = makeList(id: "inbox", name: "Inbox")
        XCTAssertEqual(
            chipListsForTaskRow([ios, inbox], hiddenListIds: []).map { $0.id },
            chipListsForTaskRow([ios, inbox]).map { $0.id }
        )
    }

    /// Unknown id in hiddenListIds — no-op, not an error.
    func test_unknownHiddenIdIsNoOp() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let result = chipListsForTaskRow([ios], hiddenListIds: ["nonexistent"])
        XCTAssertEqual(result.map { $0.id }, ["ios"])
    }

    // MARK: - AITD-506: GitHub tags (label, milestone, iteration)

    /// AITD-506: a GitHub iteration (a sprint), milestone or label is a tag — kept as a chip on
    /// the row, drawn with its own glyph, and never a list in the sidebar.
    func test_aitd506_tagFlavorsAreChipsNotDomainLists() {
        let ios = makeList(id: "ios", name: "iOS To-do", listType: "regular")
        let sprint = makeList(id: "s4", name: "Sprint 4", listType: "iteration")
        let milestone = makeList(id: "v1", name: "v1.0", listType: "milestone")
        let label = makeList(id: "bug", name: "Bug", listType: "label")

        XCTAssertEqual(chipListsForTaskRow([ios, sprint, milestone, label]).map(\.id),
                       ["ios", "s4", "v1", "bug"])
        for tag in [sprint, milestone, label] {
            XCTAssertTrue(tag.isTagList, "\(tag.listType ?? "") is a tag")
            XCTAssertFalse(tag.isDomainList, "\(tag.listType ?? "") is not a sidebar list")
        }
        XCTAssertFalse(ios.isTagList)
        XCTAssertTrue(ios.isDomainList)
        XCTAssertFalse(makeList(id: "ready", name: "Ready", listType: "status").isTagList)
    }

    /// AITD-506: an iteration's chip draws a date range, as web's lucide `CalendarRange`; a list's
    /// chip keeps its own icon.
    func test_aitd506_tagChipGlyphs() {
        XCTAssertEqual(makeList(id: "s4", name: "Sprint 4", listType: "iteration").tagSymbolName, "calendar")
        XCTAssertEqual(makeList(id: "v1", name: "v1.0", listType: "milestone").tagSymbolName, "flag")
        XCTAssertEqual(makeList(id: "bug", name: "Bug", listType: "label").tagSymbolName, "tag")
        XCTAssertNil(makeList(id: "ios", name: "iOS To-do", listType: "regular").tagSymbolName)
        XCTAssertNil(makeList(id: "inbox", name: "Inbox").tagSymbolName)
    }

    // MARK: - ADEV-955: one "+N" strip for every row

    /// ADEV-955: the iOS row, the compact row and the Mac row each capped list chips at two and
    /// wrote "+N" on their own. `TaskListChips.split` is the one rule they all draw from now.
    func testADEV_955TwoOrFewerListsDrawWithoutOverflow() {
        for count in 0...2 {
            let lists = (0..<count).map { makeList(id: "l\($0)", name: "List \($0)") }
            let split = TaskListChips<EmptyView>.split(lists)
            XCTAssertEqual(split.shown.map(\.id), lists.map(\.id))
            XCTAssertEqual(split.overflow, 0, "\(count) lists need no +N")
        }
    }

    func testADEV_955MoreThanTwoListsFoldIntoOverflow() {
        let lists = (0..<5).map { makeList(id: "l\($0)", name: "List \($0)") }
        let split = TaskListChips<EmptyView>.split(lists)
        XCTAssertEqual(split.shown.map(\.id), ["l0", "l1"])
        XCTAssertEqual(split.overflow, 3)
    }

    // MARK: - ADEV-955: one chip icon for every row

    /// ADEV-955: the iOS row drew a chip's icon from the list's kind and privacy, and the Mac row
    /// drew the list's image instead. Divergences follow iOS, so both rows ask
    /// `TaskListChipIcon.kind(of:)`: a tag's own glyph, then a globe for a public list, two people
    /// for a shared one, and "#" for a private one.
    func testADEV955AChipsIconIsTheTagGlyphThenThePrivacyGlyph() {
        XCTAssertEqual(TaskListChipIcon.kind(of: makeList(id: "bug", name: "Bug", listType: "label")),
                       .tag("tag"))
        XCTAssertEqual(TaskListChipIcon.kind(of: makeList(id: "s4", name: "Sprint 4", listType: "iteration")),
                       .tag("calendar"))

        var publicList = makeList(id: "pub", name: "Public", listType: "regular")
        publicList.privacy = .PUBLIC
        XCTAssertEqual(TaskListChipIcon.kind(of: publicList), .publicList)

        var shared = makeList(id: "sh", name: "Shared", listType: "regular")
        shared.listMembers = [
            ListMember(id: "m1", listId: "sh", userId: "u-1", role: "owner"),
            ListMember(id: "m2", listId: "sh", userId: "u-2", role: "member"),
        ]
        XCTAssertEqual(TaskListChipIcon.kind(of: shared), .shared)

        var solo = makeList(id: "solo", name: "Solo", listType: "regular")
        solo.listMembers = [ListMember(id: "m1", listId: "solo", userId: "u-1", role: "owner")]
        XCTAssertEqual(TaskListChipIcon.kind(of: solo), .privateList)
        XCTAssertEqual(TaskListChipIcon.kind(of: makeList(id: "ios", name: "iOS To-do")), .privateList)

        XCTAssertEqual(TaskListChipIcon.Kind.tag("flag").symbolName, "flag")
        XCTAssertEqual(TaskListChipIcon.Kind.publicList.symbolName, "globe")
        XCTAssertEqual(TaskListChipIcon.Kind.shared.symbolName, "person.2")
        XCTAssertEqual(TaskListChipIcon.Kind.privateList.symbolName, "number")
    }
}
