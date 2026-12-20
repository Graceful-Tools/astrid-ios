import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-959 — one lists editor for every surface. iOS task details drew its own `ListSelectionRow`
/// checklist and the Mac's popover a second one. Both are now layouts of `ListsEditor`; these pin
/// that the iOS layout keeps the rows people already see, and the rules both apps now share.
@MainActor
final class ListsEditorTests: XCTestCase {

    private func list(_ id: String, _ name: String) -> TaskList {
        TaskList(id: id, name: name, color: "#3b82f6", privacy: .PRIVATE, isVirtual: false)
    }

    /// Task details on iOS: what `ListSelectionRow` drew — a 12pt icon, 12×8 padding, 4pt apart,
    /// a circle that fills with a check, and a 300pt scroll.
    func testADEV959TheDetailLayoutKeepsTheListSelectionRows() {
        let layout = ListsEditor.Layout.detail
        XCTAssertEqual(layout.iconSize, 12)
        XCTAssertEqual(layout.rowSpacing, 4)
        XCTAssertEqual(layout.rowHorizontalPadding, 12)
        XCTAssertEqual(layout.rowVerticalPadding, 8)
        XCTAssertEqual(layout.maxHeight, 300)
        XCTAssertEqual(layout.mark, .circle)
        XCTAssertTrue(layout.centersEmptyState)
    }

    /// A tap toggles membership: on when off, off when on, nothing else touched.
    func testADEV959ATapTogglesOneListOnly() {
        XCTAssertEqual(ListsEditor.toggled(["a"], "b"), ["a", "b"])
        XCTAssertEqual(ListsEditor.toggled(["a", "b"], "a"), ["b"])
        XCTAssertEqual(ListsEditor.toggled([], "a"), ["a"])
    }

    /// The chosen lists are drawn in the lists' order (the sidebar's), whatever order they were
    /// picked in, and an id with no list is dropped. iOS drew them this way; the Mac followed the
    /// pick order until it drew this rule too.
    func testADEV959ChosenListsKeepTheSidebarOrder() {
        let lists = [list("1", "Personal"), list("2", "Work"), list("3", "Shopping")]
        XCTAssertEqual(ListsEditor.chosen(["3", "1", "gone"], in: lists).map(\.id), ["1", "3"])
        XCTAssertEqual(ListsEditor.chosen([], in: lists).map(\.id), [])
    }

    /// The editor draws, with lists and without (its empty state).
    func testADEV959TheEditorLaysOutWithAndWithoutLists() {
        for lists in [[list("1", "Personal")], []] {
            let host = UIHostingController(rootView: ListsEditor(lists: lists, selectedIds: ["1"]) { _ in })
            let size = host.sizeThatFits(in: CGSize(width: 360, height: 600))
            XCTAssertGreaterThan(size.height, 0, "\(lists.count) lists")
        }
    }
}
