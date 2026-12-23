//  ReadablePillTests.swift
//  ADEV-1117 (Jon, 2026-12-22): "Bottom row text not visible on dark themes, fix this and other pill
//  that has this. Text also seemed very long." The escalation note was Light's brown ink on a dark
//  card, and the row pills were coloured text on a faint wash of the same colour.

import SwiftUI
import XCTest
@testable import Astrid_App

final class ReadablePillTests: XCTestCase {
    /// The pill brings its own background, so its text reads whatever card it is on.
    func testADEV1117_theCardsOwnPillsRead() {
        for style in [BoardAttentionLine.style, BoardWorkingLine.style, BoardQuestionBadge.style] {
            XCTAssertGreaterThanOrEqual(contrast(style.text, style.fill), 4.5, "\(style)")
        }
    }

    func testADEV1117_theEscalationPillIsLightEnoughToSeeOnADarkCard() {
        XCTAssertGreaterThanOrEqual(contrast(BoardAttentionLine.style.fill, AstridTokens.dark.surface), 4.5)
    }

    func testADEV1117_everyStatusPillReadsInEveryTheme() {
        for (theme, palette) in AstridTokens.themes {
            for kind in [TaskBoardStatus.Kind.inbox, .ready, .doing, .waiting, .done, .custom] {
                let style = TaskBoardStatusPill.style(for: kind, palette: palette)
                XCTAssertGreaterThanOrEqual(contrast(style.text, style.fill), 4.5, "\(kind) in \(theme)")
            }
        }
    }

    func testADEV1117_theNoteIsShort() {
        XCTAssertEqual(NSLocalizedString("board.card.attention_agent_stalled", comment: ""), "Agent left task unfinished · %@")
    }

    // MARK: - WCAG contrast

    private func contrast(_ a: Color, _ b: Color) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func luminance(_ color: Color) -> Double {
        let c = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
    }
}
