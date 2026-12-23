//  MacAssigneeEditorTests.swift
//  Astrid for Mac — ADEV-959: the Who popover is the shared `AssigneeEditor`, wrapped, not a
//  third set of rows.

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import Astrid_Mac

@MainActor
final class MacAssigneeEditorTests: XCTestCase {

    /// The Mac layout keeps the popover's rows: 22pt faces, 10×5 padding, touching, no fill,
    /// "(you)" beside the name, a 10pt checkmark at least 12pt from the name.
    func testADEV959TheMacLayoutKeepsThePopoverRows() {
        let layout = AssigneeEditorLayout.mac
        XCTAssertEqual(layout.avatarSize, 22)
        XCTAssertEqual(layout.rowSpacing, 0)
        XCTAssertEqual(layout.itemSpacing, 8)
        XCTAssertEqual(layout.rowHorizontalPadding, 10)
        XCTAssertEqual(layout.rowVerticalPadding, 5)
        XCTAssertEqual(layout.fill, .none)
        XCTAssertEqual(layout.subtitle, .inlineYou)
        XCTAssertEqual(layout.minMarkGap, 12)
        XCTAssertEqual(layout.markSize, 10)
    }

    /// The Mac's options are the shared rows: the same type and the same shaping as iOS.
    func testADEV959TheMacOptionsAreTheSharedRows() {
        let rows: [AssigneeRow] = MacAssigneeOptions.rows(nil, currentUserId: "u1")
        XCTAssertEqual(rows, AssigneeRow.rows(nil, currentUserId: "u1"))
    }

    /// The shared editor lays out on the Mac with the popover's faces.
    func testADEV959TheSharedEditorLaysOutOnTheMac() {
        // Ada, and an agent with no connection: its row says so and offers to connect it (ADEV-1123).
        let rows = [AssigneeRow(userId: nil, user: nil, isCurrentUser: false),
                    AssigneeRow(userId: "u1", user: User(id: "u1", email: nil, name: "Ada", image: nil),
                                isCurrentUser: true),
                    AssigneeRow(userId: "claude", user: User(id: "claude", email: nil, name: "Claude", image: nil),
                                isCurrentUser: false, isAssignable: false)]
        let editor = AssigneeEditor(rows: rows, layout: .mac, isSelected: { $0.isUnassigned },
                                    face: { _, size in Color.clear.frame(width: size, height: size) },
                                    onPick: { _ in })
        let host = NSHostingView(rootView: editor.frame(width: 220))
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
        XCTAssertEqual(rows.map(editor.canPick), [true, true, false])
    }
}
#endif
