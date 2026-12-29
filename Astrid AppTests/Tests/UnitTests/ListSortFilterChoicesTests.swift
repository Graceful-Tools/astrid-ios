import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-1053 / ADEV-1048: the list Sort & Filters sheet offers astrid-core's `listFilterOptions`
/// answer — iOS's choices, in iOS's order, under iOS's keys — on iOS and Mac alike. Nothing here is
/// a Swift table of what the sheet offers; the expectations pin what the core must keep answering.
/// The rows those choices are drawn in are `SortFilterRowsTests` (ADEV-1451).
final class ListSortFilterChoicesTests: XCTestCase {
    private func list(_ patch: SortFilterPatch = [:]) -> TaskList { TaskList(id: "l1", name: "Work").applying(patch) }

    private func values(_ field: SortFilterField, _ patch: SortFilterPatch = [:], policyStated: Bool = false) -> [String] {
        ListSortFilterChoices.choices(field, for: list(patch), policyStated: policyStated).map(\.value)
    }

    /// The sort is iOS's: Recently completed included, Policy last and only where stated or saved.
    func testADEV1053_sortIsIOSsChoicesWithPolicyOnlyWhereItApplies() {
        let ios = ["auto", "manual", "when", "priority", "createdAt", "completedAt"]
        XCTAssertEqual(values(.sortBy), ios)
        XCTAssertEqual(values(.sortBy, policyStated: true), ios + [ListSortOptions.policy])
        XCTAssertEqual(values(.sortBy, [.sortBy: ListSortOptions.policy]), ios + [ListSortOptions.policy])
    }

    /// Every filter offers the values iOS always wrote, in its order.
    func testADEV1053_filtersAreIOSsValuesInIOSsOrder() {
        XCTAssertEqual(values(.filterCompletion), ["default", "all", "completed", "incomplete"])
        XCTAssertEqual(values(.filterAssignee), ["all", "current_user", "not_current_user", "unassigned"])
        XCTAssertEqual(values(.filterDueDate), ["all", "overdue", "today", "this_week", "this_month", "no_date"])
        XCTAssertEqual(values(.filterPriority), ["all", "3", "2", "1", "0"])
        XCTAssertEqual(values(.filterAssignedBy), ["all", "current_user", "not_current_user"])
        XCTAssertEqual(values(.filterRepeating), ["all", "not_repeating", "daily", "weekly", "monthly", "yearly", "custom"])
        XCTAssertEqual(values(.filterInLists), ["dont_filter", "in_list", "not_in_list"])
    }

    /// "In a public list" is no client's choice; a list already set to it still shows it.
    func testADEV1053_publicListsOnlyWhileSaved() {
        XCTAssertEqual(values(.filterInLists, [.filterInLists: "public_lists"]),
                       ["dont_filter", "in_list", "not_in_list", "public_lists"])
    }

    /// The other lists are the sheet's own picks, by name, never the core's "Also in" rows.
    func testADEV1053_alsoInPicksAreLeftToTheSheet() {
        XCTAssertEqual(values(.filterInLists, [.filterInLists: "list:l2"]), ["dont_filter", "in_list", "not_in_list"])
    }

    /// Every key the core asks for is one this app says, in English and in every language it ships.
    func testADEV1053_everyKeyIsInLocalizableStrings() throws {
        let rows = ListSortFilterChoices.listRows(list([.filterInLists: "public_lists"]), lists: [], projects: [],
                                                  people: [], policyStated: true)
        XCTAssertEqual(Set(rows.map(\.field)), Set(SortFilterField.onAList))
        let keys = rows.map(\.titleKey) + rows.flatMap { ListSortFilterChoices.choices($0.field, in: rows) }.map(\.titleKey)
            + ["lists.board_state.all", "lists.board_state.shown", "lists.board_state.show_all"]
        for language in ["en", "de", "ja", "zh-Hans"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: "\u{0}", table: nil), "\u{0}",
                                  "\(key) has no \(language) string")
            }
        }
    }
}
