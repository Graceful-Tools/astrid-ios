//  SolidStatusPillTests.swift
//  ADEV-753 (Jon, 2026-12-09): "Make all text like in progress a solid pill with white text that is
//  visible on all themes. For task rows and state selection in task details." The card's
//  "In progress · 5h" was blue text beside a dot, and in dark mode the detail's state chips were
//  bright white (fixed light colours) with the selected one blue text on a faint wash.

import XCTest
import SwiftUI
@testable import Astrid_App

final class SolidStatusPillTests: XCTestCase {
    func testADEV753_theWorkingLineIsASolidAccentPillWithWhiteText() {
        XCTAssertEqual(BoardWorkingLine.style, .solid(fill: Theme.accent, text: Theme.accentText))
        XCTAssertEqual(AstridTokens.light.accentText, AstridTokens.dark.accentText)
        XCTAssertEqual(AstridTokens.light.accentText, AstridTokens.ocean.accentText)
    }

    func testADEV753_theSelectedStateChipIsSolidAccentWithWhiteTextInEveryTheme() {
        for palette in [AstridTokens.light, AstridTokens.dark, AstridTokens.ocean] {
            let chip = StatusChipStyle.colors(selected: true, palette: palette)
            XCTAssertEqual(chip.fill, palette.accent)
            XCTAssertEqual(chip.text, palette.accentText)
        }
    }

    func testADEV753_anUnselectedStateChipFollowsTheTheme() {
        let dark = StatusChipStyle.colors(selected: false, palette: AstridTokens.dark)
        XCTAssertEqual(dark.fill, AstridTokens.dark.pillBg)
        XCTAssertEqual(dark.text, AstridTokens.dark.textPrimary)
        // The bug: dark mode drew light's background, a white chip on a dark screen.
        XCTAssertNotEqual(dark.fill, AstridTokens.light.bgSecondary)
        let ocean = StatusChipStyle.colors(selected: false, palette: AstridTokens.ocean)
        XCTAssertEqual(ocean.text, AstridTokens.ocean.textPrimary)
    }
}
