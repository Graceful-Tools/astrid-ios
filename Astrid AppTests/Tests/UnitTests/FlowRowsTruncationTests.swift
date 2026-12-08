//  FlowRowsTruncationTests.swift
//  ADEV-690: a card's pills and date wrap to the next line, and one too wide for the row truncates.
//
//  THE BUG: a board card's metadata row (id, the "Waiting on you · 1h ago" pill, the due date) was one
//  HStack. The id and pill refused to shrink, so the date got what was left and wrapped one letter
//  per line ("T o m o r r o w"). The row now packs through FlowLayout / FlowRows, and an item wider
//  than the whole row is offered the row's width, so its single line truncates instead of
//  overflowing the card.

import XCTest
import CoreGraphics
@testable import Astrid_App

final class FlowRowsTruncationTests: XCTestCase {

    /// The screenshot's card: id 80 and pill 170 fill a 260pt row (80 + 8 + 170 = 258), so
    /// "Tomorrow" (70) wraps to a line of its own at its full width; nothing is squeezed.
    func testADEV690DateWrapsToItsOwnLineAtFullWidth() {
        let widths: [CGFloat] = [80, 170, 70]
        let fitted = FlowRows.fittedWidths(widths, maxWidth: 260)
        XCTAssertEqual(fitted, widths, "items that fit the row keep their own width")
        XCTAssertEqual(FlowRows.rows(itemWidths: fitted, maxWidth: 260, spacing: 8), [[0, 1], [2]])
    }

    /// An item wider than the row is capped at the row's width, so a one-line label truncates.
    func testADEV690AnOverWideItemIsCappedAtTheRowWidth() {
        XCTAssertEqual(FlowRows.fittedWidths([500, 60], maxWidth: 200), [200, 60])
    }

    /// The items after a capped one still pack normally.
    func testADEV690ItemsAfterACappedOneStillWrap() {
        let fitted = FlowRows.fittedWidths([500, 60, 60], maxWidth: 200)
        XCTAssertEqual(FlowRows.rows(itemWidths: fitted, maxWidth: 200, spacing: 8), [[0], [1, 2]])
    }

    /// No width proposed (sizing itself in a scroll view): nothing to cap against.
    func testADEV690NoCapWithoutAWidth() {
        XCTAssertEqual(FlowRows.fittedWidths([500, 60], maxWidth: .infinity), [500, 60])
    }
}
