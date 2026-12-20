//  MacPriorityEditorTests.swift
//  Astrid for Mac — ADEV-959: the Mac's priority picker is the shared `PriorityEditor`, wrapped,
//  not a fourth copy of the four buttons.

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import Astrid_Mac

@MainActor
final class MacPriorityEditorTests: XCTestCase {

    private func laidOut<V: View>(_ view: V) -> NSSize {
        let host = NSHostingView(rootView: view.fixedSize())
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    /// The shared editor lays out on the Mac at the size MacPriorityPicker always drew: four 22pt
    /// squares, 6pt apart.
    func testADEV959TheSharedEditorLaysOutAtTheMacSize() {
        let size = laidOut(PriorityEditor(selection: .high, layout: .mac) { _ in })
        XCTAssertEqual(size.width, 4 * 22 + 3 * 6, accuracy: 0.5)
        XCTAssertEqual(size.height, 22, accuracy: 0.5)
    }

    /// The Mac's layouts are desktop-compact squares (0c1c83d4): 6pt apart inline, 8 in the popover.
    func testADEV959TheMacLayoutsAreDesktopCompactSquares() {
        for layout in [PriorityEditor.Layout.mac, .macPopover] {
            XCTAssertEqual(layout.buttonWidth, 22)
            XCTAssertEqual(layout.buttonHeight, 22)
            XCTAssertFalse(layout.fillsWidth)
        }
        XCTAssertEqual(PriorityEditor.Layout.mac.spacing, 6)
        XCTAssertEqual(PriorityEditor.Layout.macPopover.spacing, 8)
    }

    /// The Mac's choices are the editor's, and its button size is the editor's Mac layout.
    func testADEV959TheMacPickerTakesTheEditorsChoicesAndSize() {
        XCTAssertEqual(MacTaskVisuals.allPriorities, PriorityEditor.options)
        XCTAssertEqual(MacPriorityPicker.buttonWidth, PriorityEditor.Layout.mac.buttonWidth)
        XCTAssertEqual(MacPriorityPicker.buttonHeight, PriorityEditor.Layout.mac.buttonHeight)
    }
}
#endif
