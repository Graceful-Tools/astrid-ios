//  RowTextColumnTests.swift
//  ADEV-454: "Improve horizontal alignment of text". The list header's title ("My Tasks - Today")
//  started six points left of the task titles under it: the header placed its menu glyph and
//  title with its own numbers (22 + 24 + 10 = 56), while the rows put text at
//  16 + 34 + 12 = 62 from the tokens. Both now come from `RowTextColumn`.

import XCTest
@testable import Astrid_App

final class RowTextColumnTests: XCTestCase {

    /// The text column is DS11's 62: row padding, the leading control, the row gap.
    func testADEV_454TextColumnIsTheTokensColumn() {
        XCTAssertEqual(RowTextColumn.textInset, 62)
        XCTAssertEqual(RowTextColumn.textInset, AstridTokens.Layout.Comfortable.detailIconColumn,
                       "the row's text column and the details panel's field column are one column (DS11)")
    }

    /// The header's title starts where the task titles start.
    func testADEV_454HeaderTitleStartsAtTheRowTextColumn() {
        let icon = HamburgerMenuIcon.size
        let padding = RowTextColumn.centeringInLeadingColumn(width: icon)
        XCTAssertEqual(padding.leading + icon + padding.trailing, RowTextColumn.textInset, accuracy: 0.001)
    }

    /// The menu glyph is centred over the checkboxes, which are centred in the leading control.
    func testADEV_454MenuGlyphIsCentredOverTheLeadingControl() {
        let icon = HamburgerMenuIcon.size
        let padding = RowTextColumn.centeringInLeadingColumn(width: icon)
        let checkboxCentre = RowTextColumn.paddingX + RowTextColumn.control / 2
        XCTAssertEqual(padding.leading + icon / 2, checkboxCentre, accuracy: 0.001)
    }
}
