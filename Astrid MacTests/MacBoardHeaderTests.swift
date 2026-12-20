//  MacBoardHeaderTests.swift
//  ADEV-490: "implement the iOS board view header on all platforms". On the Mac a column's header
//  had no state symbol, and its title started at the column's padding, in line with nothing. It
//  now follows iOS (ADEV-483) at the Mac's density: the symbol over the cards' leading controls,
//  the title at the cards' text column. Measured from the column's content edge (inside its body
//  padding), which the header, the cards and the add field share.

#if os(macOS)
import AppKit
import XCTest
@testable import Astrid_Mac

@MainActor
final class MacBoardHeaderTests: XCTestCase {

    private typealias Geometry = BoardColumnGeometry.Compact

    /// The geometry describes the control the card actually draws.
    func testADEV_490GeometryUsesTheCardsOwnControl() {
        XCTAssertEqual(Geometry.control, MacTaskVisuals.detailCheckboxSize)
        XCTAssertEqual(Geometry.cardPadding, AstridTokens.Layout.Compact.boardCardPaddingX)
    }

    /// The symbol is centred over the cards' leading controls.
    func testADEV_490SymbolSitsOverTheControls() {
        let padding = Geometry.headerSymbolPadding
        XCTAssertEqual(padding.leading + Geometry.symbolSize / 2,
                       Geometry.cardPadding + Geometry.control / 2, accuracy: 0.001)
    }

    /// The column title starts where the card titles start, symbol or not.
    func testADEV_490TitleStartsAtTheCardsTextColumn() {
        let padding = Geometry.headerSymbolPadding
        let cardText = Geometry.cardPadding + Geometry.control + Geometry.gap
        XCTAssertEqual(padding.leading + Geometry.symbolSize + padding.trailing, cardText, accuracy: 0.001)
        XCTAssertEqual(Geometry.textInset, cardText, accuracy: 0.001)
    }

    /// The add field's control starts at the cards' inset and keeps their column width.
    func testADEV_490AddFieldSharesTheControlColumn() {
        XCTAssertEqual(MacQuickAddBar.horizontalPadding(.boardColumn), Geometry.cardPadding)
        XCTAssertEqual(MacQuickAddBar.controlWidth(.boardColumn), Geometry.control)
        XCTAssertNil(MacQuickAddBar.controlWidth(.list), "the list's add row keeps its own control")
    }

    /// ADEV-955: the add card is drawn like the card above it — a row's corners and insets in the
    /// list, a board card's corners on the board — from the layout tokens, not its own literals.
    func testADEV_955AddCardTakesTheRowAndCardShape() {
        XCTAssertEqual(MacQuickAddBar.cornerRadius(.list), AstridTokens.Layout.Compact.rowRadius)
        XCTAssertEqual(MacQuickAddBar.cornerRadius(.boardColumn), AstridTokens.Layout.Compact.boardCardRadius)
        XCTAssertEqual(MacQuickAddBar.horizontalPadding(.list), AstridTokens.Layout.Compact.rowPaddingX)
    }

    /// ADEV-1004: the list's add bar is the composer's field at the compact density, so its insets,
    /// corners, stroke and face come from the core's compact composer tokens (DS45), as iOS's
    /// field reads the comfortable ones (DS44, ADEV-962).
    func testADEV1004_listAddBarReadsTheCompactComposerTokens() {
        let compact = AstridTokens.Layout.Compact.self
        XCTAssertEqual(MacQuickAddBar.horizontalPadding(.list), compact.composerFieldPaddingX)
        XCTAssertEqual(MacQuickAddBar.verticalPadding(.list), compact.composerFieldPaddingY)
        XCTAssertEqual(MacQuickAddBar.cornerRadius(.list), compact.composerFieldRadius)
        XCTAssertEqual(MacQuickAddBar.borderWidth, compact.composerFieldBorderWidth)
        XCTAssertEqual(MacQuickAddBar.controlSize(scale: 1.5),
                       MacTaskVisuals.rowCheckboxSize(scale: 1.5) * compact.composerAssigneeScale,
                       accuracy: 0.001)
        // The numbers the Mac drew before the tokens existed: nothing moves.
        XCTAssertEqual(compact.composerFieldPaddingX, 12)
        XCTAssertEqual(compact.composerFieldPaddingY, 9)
        XCTAssertEqual(compact.composerFieldRadius, 8)
        XCTAssertEqual(compact.composerFieldBorderWidth, 0.5)
        XCTAssertEqual(compact.composerAssigneeScale, 1)
    }

    /// Every symbol iOS draws is compiled into the Mac app too, as a template the theme colours.
    func testADEV_490EverySymbolIsInTheMacApp() throws {
        for symbol in BoardColumnSymbol.allCases {
            let image = try XCTUnwrap(NSImage(named: symbol.assetName), symbol.assetName)
            XCTAssertTrue(image.isTemplate, symbol.assetName)
        }
    }
}
#endif
