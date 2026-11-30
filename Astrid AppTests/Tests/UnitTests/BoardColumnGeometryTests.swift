//  BoardColumnGeometryTests.swift
//  ADEV-483: "Update the board headers and row checkbox alignment". On the board the checkboxes
//  sat 6pt right of the list header's hamburger and the card titles 6pt right of the list title
//  (the column's 6pt wall and 6pt body padding came on top of a 10pt card padding), and the column
//  titles started 12pt in. Measured from the column edge, which is where the list's card edge is.

import UIKit
import XCTest
@testable import Astrid_App

final class BoardColumnGeometryTests: XCTestCase {

    /// The list header's hamburger centre and title start, from its card edge (ADEV-454).
    private var listGlyphCentre: CGFloat {
        RowTextColumn.centeringInLeadingColumn(width: HamburgerMenuIcon.size).leading + HamburgerMenuIcon.size / 2
    }

    /// 1. A card's checkbox is centred under the hamburger.
    func testADEV_483CardCheckboxSitsUnderTheHamburger() {
        XCTAssertEqual(BoardColumnGeometry.cardControlCentre, listGlyphCentre, accuracy: 0.001)
        XCTAssertEqual(BoardColumnGeometry.cardControlCentre, 33, accuracy: 0.001)
    }

    /// 4. A card's title starts where the list title and the list's task titles start.
    func testADEV_483CardTitleStartsAtTheListTextColumn() {
        XCTAssertEqual(BoardColumnGeometry.cardTextStart, RowTextColumn.textInset, accuracy: 0.001)
    }

    /// 2 and 3. The header's symbol sits over the checkboxes and its title at the text column.
    func testADEV_483HeaderSymbolAndTitleShareTheColumns() {
        XCTAssertEqual(BoardColumnGeometry.symbolSize, HamburgerMenuIcon.size, "the symbol echoes the hamburger")
        let padding = BoardColumnGeometry.headerSymbolPadding
        let size = BoardColumnGeometry.symbolSize
        XCTAssertEqual(padding.leading + size / 2, BoardColumnGeometry.cardControlCentre, accuracy: 0.001)
        XCTAssertEqual(padding.leading + size + padding.trailing, BoardColumnGeometry.cardTextStart, accuracy: 0.001)
    }

    /// 1. The add-task footer's control starts where the cards' controls start.
    func testADEV_483FooterControlLinesUpWithTheCards() {
        XCTAssertEqual(BoardColumnGeometry.footerLeadingPadding + RowTextColumn.control / 2,
                       BoardColumnGeometry.cardControlCentre, accuracy: 0.001)
    }

    /// 2. One symbol per state, as listed in the task; a custom column has none.
    func testADEV_483EachStateHasItsSymbol() {
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "inbox", kind: .inbox), .ideas)
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "ready", kind: .status), .ready)
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "doing", kind: .status), .doing)
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "waiting", kind: .status), .waiting)
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: GoalSignalsWording.resultsColumnRole, kind: .status), .results)
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "done", kind: .done), .done)
        XCTAssertNil(BoardColumnSymbol.forColumn(id: "custom-review", kind: .status))
        XCTAssertTrue(BoardColumnSymbol.doing.turns)
        XCTAssertFalse(BoardColumnSymbol.waiting.turns)
    }

    /// 2. Every symbol is in the asset catalog, as a template so the theme colours it.
    func testADEV_483EverySymbolIsATemplateAsset() throws {
        for symbol in BoardColumnSymbol.allCases {
            let image = try XCTUnwrap(UIImage(named: symbol.assetName, in: Bundle(for: TaskService.self), with: nil),
                                      symbol.assetName)
            XCTAssertEqual(image.renderingMode, .alwaysTemplate, symbol.assetName)
        }
    }

    /// The gear turns at a steady rate, from the clock.
    func testADEV_483TheGearTurnsOncePerPeriod() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertEqual(BoardColumnSymbolView.angle(at: start), 0, accuracy: 0.001)
        XCTAssertEqual(BoardColumnSymbolView.angle(at: start.addingTimeInterval(BoardColumnSymbolView.secondsPerTurn / 4)),
                       90, accuracy: 0.001)
    }
}
