//  MacSubtasksTogglePlacementTests.swift
//  Regression guard for Task ba1deb9d, second correction — "confirmed works on iOS. but not on
//  Mac apps. Need to update sort and list settings on Mac."
//
//  The same placement mistake, one platform later: on iOS the toggle first shipped in the Admin
//  tab and had to move to Sort & Filters; on Mac it first shipped in the list Edit sheet and has
//  to move to the Filter sheet. Both times the reason is the same one web states in
//  list-sort-and-filters.tsx — it decides what the list VIEW renders.
//
//  The third test is the one that matters long-term: showSubtasks must NOT be folded into a
//  filter's save, or an unrelated sort change would carry a value and reset someone's toggle.

#if os(macOS)
import XCTest
@testable import Astrid_Mac

final class MacSubtasksTogglePlacementTests: XCTestCase {

    private func macSource(_ relative: String) throws -> String {
        try String(contentsOf: RepositoryLocator.root
            .appendingPathComponent("Astrid Mac").appendingPathComponent(relative), encoding: .utf8)
    }

    func testTheToggleIsInTheFilterSheet() throws {
        XCTAssertTrue(try macSource("Views/MacFilterSheet.swift").contains("lists.show_subtasks"),
                      "Sort & filters is where it belongs on Mac too (task ba1deb9d)")
    }

    func testTheToggleIsNotInTheEditSheet() throws {
        XCTAssertFalse(try macSource("Views/MacListEditSheet.swift").contains("showSubtasks"),
                       "The edit sheet is the Mac's admin surface; this is a display setting")
    }

    /// It writes on its own, guarded — never as part of a filter's save, which sends only the
    /// fields that changed (`ListViewEditor`, ADEV-1451).
    @MainActor
    func testItIsNotFoldedIntoAFilterSave() {
        XCTAssertEqual(Set(ListViewEditor.updates([.sortBy: "when", .filterPriority: "3"]).keys),
                       ["sortBy", "filterPriority"])
        XCTAssertFalse(SortFilterField.onAList.contains { $0.rawValue == "showSubtasks" })
    }

    func testTheWriteUsesTheSharedPayloadGuard() throws {
        XCTAssertTrue(try macSource("Views/MacFilterSheet.swift")
            .contains("ListSubtaskVisibility.payloadValue"),
                      "Only an actual change may be sent — same guard as iOS")
    }
}
#endif
