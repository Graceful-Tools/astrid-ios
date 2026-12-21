import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-1053 / ADEV-1048: the list Sort & Filters sheet offers astrid-core's `listFilterOptions`
/// answer — iOS's choices, in iOS's order, under iOS's keys — on iOS and Mac alike. Nothing here is
/// a Swift table of what the sheet offers; the expectations pin what the core must keep answering.
final class ListSortFilterChoicesTests: XCTestCase {
    private func values(_ field: ListSortFilterChoices.Field, _ settings: ListFilterSettings = .init(id: "l1"),
                        policyStated: Bool = false) -> [String] {
        ListSortFilterChoices.choices(field, for: settings, policyStated: policyStated).map(\.value)
    }

    /// The sort is iOS's: Recently completed included, Policy last and only where stated or saved.
    func testADEV1053_sortIsIOSsChoicesWithPolicyOnlyWhereItApplies() {
        let ios = ["auto", "manual", "when", "priority", "createdAt", "completedAt"]
        XCTAssertEqual(values(.sortBy), ios)
        XCTAssertEqual(values(.sortBy, policyStated: true), ios + [ListSortOptions.policy])
        XCTAssertEqual(values(.sortBy, .init(id: "l1", sortBy: ListSortOptions.policy)), ios + [ListSortOptions.policy])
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
        XCTAssertEqual(values(.filterInLists, .init(id: "l1", filterInLists: "public_lists")),
                       ["dont_filter", "in_list", "not_in_list", "public_lists"])
    }

    /// The other lists are the sheet's own picks, by name, never the core's "Also in" rows.
    func testADEV1053_alsoInPicksAreLeftToTheSheet() {
        XCTAssertEqual(values(.filterInLists, .init(id: "l1", filterInLists: "list:l2")),
                       ["dont_filter", "in_list", "not_in_list"])
    }

    /// Every key the core asks for is one this app says, in English and in every language it ships.
    func testADEV1053_everyKeyIsInLocalizableStrings() throws {
        let all = ListSortFilterChoices.choices(for: .init(id: "l1", filterInLists: "public_lists"), policyStated: true)
        XCTAssertEqual(Set(all.keys), Set(ListSortFilterChoices.Field.allCases))
        for choice in all.values.joined() {
            XCTAssertNotEqual(choice.label, choice.titleKey, "\(choice.titleKey) is not in Localizable.strings")
            for language in ["de", "ja", "zh-Hans"] {
                let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
                let localized = try XCTUnwrap(Bundle(path: path))
                    .localizedString(forKey: choice.titleKey, value: "\u{0}", table: nil)
                XCTAssertNotEqual(localized, "\u{0}", "\(choice.titleKey) has no \(language) string")
            }
        }
    }

    /// The Mac sheet is the same answer, through the same helper.
    func testADEV1053_settingsAreReadOffTheList() {
        var list = TaskList(id: "l1", name: "Work")
        list.sortBy = "completedAt"
        list.filterInLists = "public_lists"
        let settings = ListSortFilterChoices.settings(list)
        XCTAssertEqual(settings.sortBy, "completedAt")
        XCTAssertEqual(values(.filterInLists, settings).last, "public_lists")
    }
}
