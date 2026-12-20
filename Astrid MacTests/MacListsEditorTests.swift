//  MacListsEditorTests.swift
//  Astrid for Mac — ADEV-959: the Mac's list popover is the shared `ListsEditor`, wrapped,
//  not a second checklist.

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import Astrid_Mac

@MainActor
final class MacListsEditorTests: XCTestCase {

    private func list(_ id: String, _ name: String) -> TaskList {
        TaskList(id: id, name: name, color: "#3b82f6", privacy: .PRIVATE, isVirtual: false)
    }

    /// The Mac layout keeps the popover's rows: a 12pt icon, 8×5 padding, 2pt apart, a checkmark
    /// on an accent tint, and a 260pt scroll.
    func testADEV959TheMacLayoutKeepsThePopoverRows() {
        let layout = ListsEditor.Layout.mac
        XCTAssertEqual(layout.iconSize, 12)
        XCTAssertEqual(layout.rowSpacing, 2)
        XCTAssertEqual(layout.rowHorizontalPadding, 8)
        XCTAssertEqual(layout.rowVerticalPadding, 5)
        XCTAssertEqual(layout.maxHeight, 260)
        XCTAssertEqual(layout.mark, .check)
        XCTAssertFalse(layout.centersEmptyState)
    }

    /// The chips are the editor's chosen lists, in the sidebar's order.
    func testADEV959TheChipsFollowTheSharedOrder() {
        let lists = [list("1", "Personal"), list("2", "Work")]
        XCTAssertEqual(MacListPicker.chips(for: ["2", "1"], in: lists).map(\.id), ["1", "2"])
    }

    /// The shared editor lays out on the Mac, with lists and without.
    func testADEV959TheSharedEditorLaysOutOnTheMac() {
        for lists in [[list("1", "Personal")], []] {
            let host = NSHostingView(rootView: ListsEditor(lists: lists, selectedIds: [], layout: .mac) { _ in }
                .frame(width: 240))
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0, "\(lists.count) lists")
        }
    }
}
#endif
