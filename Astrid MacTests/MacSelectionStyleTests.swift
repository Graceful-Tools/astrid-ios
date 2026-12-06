//  MacSelectionStyleTests.swift
//  Astrid for Mac — Task b8d1ec16: selection border must be subtle (thin), not heavy.

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import Astrid_Mac

final class MacSelectionStyleTests: XCTestCase {

    func testSelectedBorderIsSubtle() {
        let sel = MacSelectionStyle.borderWidth(isSelected: true)
        let unsel = MacSelectionStyle.borderWidth(isSelected: false)
        XCTAssertGreaterThan(sel, unsel, "Selected must be visible vs unselected")
        XCTAssertLessThanOrEqual(sel, 1.5, "Selected border must stay subtle (no heavy 2.5pt)")
        XCTAssertLessThan(sel, 2.5, "Must be subtler than the old iOS 2.5pt border")
        XCTAssertEqual(unsel, 0.5)
    }

    /// Hover affordance (77225941). A selected row is tinted `bg-selected` (ADEV-612, DS3/DS5 with
    /// task 16392d99), which overrules the white selected card of 0f695ef2; the outline stays.
    func testHoverTierAndSelectedRowTint() {
        let normal = MacSelectionStyle.fill(isSelected: false, hovering: false)
        let hover = MacSelectionStyle.fill(isSelected: false, hovering: true)
        let selected = MacSelectionStyle.fill(isSelected: true, hovering: false)
        XCTAssertNotEqual(hover, normal, "Hover must be visible vs normal")
        XCTAssertNotEqual(selected, normal, "A selected row is tinted, not the plain card surface")
        // The border also carries selection, and selection suppresses the hover wash.
        XCTAssertNotEqual(MacSelectionStyle.borderColor(isSelected: true),
                          MacSelectionStyle.borderColor(isSelected: false))
        XCTAssertEqual(MacSelectionStyle.fill(isSelected: true, hovering: true), selected)
        // Border also distinguishes hover from normal.
        XCTAssertNotEqual(MacSelectionStyle.borderColor(isSelected: false, hovering: true),
                          MacSelectionStyle.borderColor(isSelected: false, hovering: false))
    }
}
#endif

// MARK: - Hover colour parity with the web (reported: "the hover task color is off")

extension MacSelectionStyleTests {

    /// The web hovers rows with its `--theme-bg-hover` token; Mac tinted them with a 4% accent
    /// wash instead, which read blue. Theme.bgHover mirrors the web token per theme.
    func testHoverUsesTheWebHoverTokenNotAnAccentWash() {
        XCTAssertEqual(MacSelectionStyle.fill(isSelected: false, hovering: true), Theme.bgHover)
        XCTAssertNotEqual(MacSelectionStyle.fill(isSelected: false, hovering: true),
                          Theme.accent.opacity(0.04), "The blue accent wash is not what the web does")
    }

    func testRestingRowKeepsTheCardSurface() {        XCTAssertEqual(MacSelectionStyle.fill(isSelected: false, hovering: false), Theme.bgSecondary)
    }

    /// A selected row keeps its selected tint under the pointer, not the hover fill.
    func testSelectedRowIgnoresHoverFill() {
        XCTAssertEqual(MacSelectionStyle.fill(isSelected: true, hovering: true), Theme.bgSelected)
    }
}

// MARK: - ADEV-612: a selected row is tinted, the sidebar is outlined (DS5)

extension MacSelectionStyleTests {

    /// ADEV-612: in Dark the selected row drew the same surface as its neighbours. The register
    /// says `bg-selected` (`#1E3A8A` Dark, `#EFF6FF` Light), as iOS and Windows draw it.
    func testADEV612SelectedRowIsBgSelected() {
        XCTAssertEqual(MacSelectionStyle.fill(isSelected: true, hovering: false), Theme.bgSelected)
        XCTAssertNotEqual(MacSelectionStyle.fill(isSelected: true, hovering: false), Theme.bgSecondary)
    }

    /// ADEV-612: the Mac's `bgSelectedBorder` was Light's value in every theme.
    func testADEV612SelectedBorderFollowsTheTheme() {
        XCTAssertEqual(Theme.Dark.bgSelectedBorder, AstridTokens.dark.bgSelectedBorder)
        XCTAssertNotEqual(AstridTokens.dark.bgSelectedBorder, AstridTokens.light.bgSelectedBorder)
        XCTAssertEqual(Theme.themed(mode: "dark", light: .red, dark: .green, ocean: .blue), .green)
    }

    /// ADEV-612, DS5: the sidebar's selection is the accent outline at 55%, 1.5 wide, with the
    /// surface untouched inside it, and AppKit's grey highlight turned off.
    func testADEV612SidebarSelectionIsTheOutline() {
        XCTAssertEqual(MacSidebarSelection.outlineWidth, AstridTokens.Size.Compact.selectionOutline)
        XCTAssertEqual(MacSidebarSelection.outlineWidth, 1.5)
        XCTAssertEqual(MacSidebarSelection.outlineColor(isSelected: true),
                       Theme.accent.opacity(AstridTokens.State.selectionOutlineOpacity))
        XCTAssertEqual(MacSidebarSelection.outlineColor(isSelected: false), Color.clear)
        XCTAssertEqual(MacSidebarSelection.highlightStyle, NSTableView.SelectionHighlightStyle.none)
    }
}
