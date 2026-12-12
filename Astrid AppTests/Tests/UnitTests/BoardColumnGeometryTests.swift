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

    // MARK: ADEV-864 — no side walls ("rails"); wider cards, the same space either side of the checkbox

    /// The column has no side walls any more (5pt since ADEV-806, 6pt before), and the well's side
    /// padding is 4pt (it was 6pt), so each card is 7pt wider on both sides. The card's leading
    /// padding is then the checkbox-to-title gap, 12pt either side of the checkbox, and the
    /// checkbox is still centred under the list header's hamburger at the same size.
    func testADEV_864NoWallsAndTheCheckboxHasEqualSpaceEitherSide() {
        XCTAssertEqual(BoardColumnGeometry.wall, 0, accuracy: 0.001, "no rails")
        XCTAssertEqual(BoardColumnGeometry.cardEdgeInset, 4, accuracy: 0.001, "5pt wall + 6pt body was 11")
        XCTAssertEqual(BoardColumnGeometry.cardLeadingPadding, RowTextColumn.gap, accuracy: 0.001,
                       "the card's padding before the checkbox equals the gap after it")
        XCTAssertEqual(BoardColumnGeometry.cardLeadingPadding, 12, accuracy: 0.001)
        XCTAssertEqual(BoardColumnGeometry.cardControlCentre, listGlyphCentre, accuracy: 0.001)
        XCTAssertEqual(RowTextColumn.control, AstridTokens.Size.Comfortable.leadingControl)
        XCTAssertEqual(BoardColumnGeometry.cardTextStart, RowTextColumn.textInset, accuracy: 0.001)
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

    /// ADEV-817: a testing or experimenting column someone added has the deciding art when empty
    /// (ADEV-604), so its header carries a symbol too, picked by the same loose name rule.
    func testADEV_817TestingColumnsHaveAHeaderSymbol() {
        for name in ["Testing", "Experimenting", "QA", "A/B tests", "User testing", "Trial run"] {
            XCTAssertEqual(BoardColumnSymbol.forColumn(id: "custom-1", kind: .status, name: name), .testing, name)
        }
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "testing", kind: .status), .testing, "no name: the role")
        XCTAssertNil(BoardColumnSymbol.forColumn(id: "custom-review", kind: .status, name: "Review"))
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: "ready", kind: .status, name: "Testing"), .ready,
                       "a renamed built-in keeps its own symbol")
        XCTAssertEqual(BoardColumnSymbol.forColumn(id: GoalSignalsWording.resultsColumnRole, kind: .status, name: "A/B results"),
                       .results, "Pending results keeps its A|B")
        XCTAssertNil(BoardColumnSymbol.testing.accent)
        XCTAssertFalse(BoardColumnSymbol.testing.animates)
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

    // MARK: ADEV-511 — the green light lit, a glowing bulb, falling sand (Jon on ADEV-490)

    func testADEV_511ThreeSymbolsCarryAnAccent() {
        XCTAssertEqual(BoardColumnSymbol.ready.accent, .greenLamp)
        XCTAssertEqual(BoardColumnSymbol.ideas.accent, .glowingBulb)
        XCTAssertEqual(BoardColumnSymbol.waiting.accent, .fallingSand)
        XCTAssertNil(BoardColumnSymbol.doing.accent)
        XCTAssertNil(BoardColumnSymbol.results.accent)
        XCTAssertNil(BoardColumnSymbol.done.accent)
    }

    func testADEV_511TheGearAndTheSandMoveNothingElse() {
        XCTAssertEqual(BoardColumnSymbol.allCases.filter(\.animates), [.doing, .waiting])
    }

    /// The sand runs through once per glass, from the clock, so every hourglass agrees.
    func testADEV_511TheSandRunsOutOncePerGlass() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let glass = BoardColumnSymbol.secondsPerGlass
        XCTAssertEqual(BoardColumnSymbol.sandRemaining(at: start), 1, accuracy: 0.001)
        XCTAssertEqual(BoardColumnSymbol.sandRemaining(at: start.addingTimeInterval(glass / 2)), 0.5, accuracy: 0.001)
        XCTAssertEqual(BoardColumnSymbol.sandRemaining(at: start.addingTimeInterval(glass * 0.99)), 0.01, accuracy: 0.001)
        XCTAssertEqual(BoardColumnSymbol.sandRemaining(at: start.addingTimeInterval(glass)), 1, accuracy: 0.001)
    }

    /// What leaves the top bulb arrives in the bottom one, and the sand stays inside the glass.
    func testADEV_511SandLeavesTheTopAndPilesAtTheBottom() {
        let full = BoardSymbolAccents.sand(remaining: 1)
        let half = BoardSymbolAccents.sand(remaining: 0.5)
        let empty = BoardSymbolAccents.sand(remaining: 0)
        XCTAssertGreaterThan(full.topHeight, half.topHeight)
        XCTAssertEqual(empty.topHeight, 0, accuracy: 0.001)
        XCTAssertEqual(full.pileHeight, 0, accuracy: 0.001)
        XCTAssertGreaterThan(empty.pileHeight, half.pileHeight)
        XCTAssertLessThanOrEqual(full.topHeight, BoardSymbolAccents.neckY - BoardSymbolAccents.glassTopY)
        XCTAssertLessThanOrEqual(empty.pileHeight, BoardSymbolAccents.glassBottomY - BoardSymbolAccents.neckY)
        XCTAssertTrue(half.streamFalls)
        XCTAssertFalse(empty.streamFalls)
    }

    /// The lamp and the glow are drawn, so the art no longer carries them: Ready's bottom lamp is
    /// an outline the green fills, and the bulb's old highlight arc is where the filament goes.
    func testADEV_511TheArtLeavesRoomForTheAccents() throws {
        func svg(_ symbol: BoardColumnSymbol) throws -> String {
            let url = RepositoryLocator.root
                .appendingPathComponent("Astrid App/Resources/BoardSymbols.xcassets/\(symbol.assetName).imageset/\(symbol.assetName).svg")
            return try String(contentsOf: url, encoding: .utf8)
        }
        XCTAssertFalse(try svg(.ready).contains("fill=\"#000\""), "Ready's lamp is filled by the accent, in green")
        XCTAssertFalse(try svg(.ideas).contains("M12 7.5a2.5 2.5 0 0 0-2.5 2.5"), "the filament replaces the highlight arc")
        XCTAssertFalse(try svg(.waiting).contains("M9.5 19.5h5"), "the falling sand replaces the drawn pile")
    }
}
