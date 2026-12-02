//  EmptyArtBadgeTests.swift
//  ADEV-527: an empty Doing or Waiting column's hi-fi frame carries a badge over its top-right
//  corner, as web's does (astrid-web ADEV-501, `BoardEmptyBadge`): Doing's turning gear covers the
//  frame's progress bar, Waiting's hourglass covers its clock. iOS drew the frame bare, so Jon saw
//  a progress bar and a clock where web shows a gear and an hourglass.

import XCTest
@testable import Astrid_App

final class EmptyArtBadgeTests: XCTestCase {
    func testADEV527_doingGetsTheGearAndWaitingTheHourglass() {
        XCTAssertEqual(BoardColumnSymbol.emptyArtBadge(for: .doing), .doing)
        XCTAssertEqual(BoardColumnSymbol.emptyArtBadge(for: .waiting), .waiting)
        XCTAssertTrue(BoardColumnSymbol.doing.turns, "Doing's badge is the turning gear")
        XCTAssertEqual(BoardColumnSymbol.waiting.accent, .fallingSand, "Waiting's badge pours sand")
    }

    func testADEV527_theOtherColumnsKeepTheirFrameBare() {
        for state in [EmpathyArtState.inbox, .ready, .done] {
            XCTAssertNil(BoardColumnSymbol.emptyArtBadge(for: state), "\(state)")
        }
        XCTAssertNil(BoardColumnSymbol.emptyArtBadge(for: nil), "a custom column has no frame")
    }

    /// The badge sits where web's does (`styles/components.css` `.board-empty-badge`), in the
    /// frame's own proportions, and is white with web's grey ink whatever the theme.
    func testADEV527_theBadgeSitsInTheFramesTopRightCornerAsOnWeb() {
        XCTAssertEqual(EmptyArtBadgeGeometry.top, 0.01)
        XCTAssertEqual(EmptyArtBadgeGeometry.leading, 0.71)
        XCTAssertEqual(EmptyArtBadgeGeometry.size, 0.27)
        XCTAssertEqual(EmptyArtBadgeGeometry.cornerRadius, 0.2)
        XCTAssertEqual(EmptyArtBadgeGeometry.glyph, 0.8)
        XCTAssertLessThanOrEqual(EmptyArtBadgeGeometry.leading + EmptyArtBadgeGeometry.size, 1)
    }
}
