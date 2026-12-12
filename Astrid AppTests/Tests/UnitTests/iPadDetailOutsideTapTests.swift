//  iPadDetailOutsideTapTests.swift
//  Regression guard for ADEV-860 — "[ipad] tapping outside task details should close task details".
//
//  The iPad detail panel closed on ✕, a swipe, tapping its row again or a list switch. A tap on the
//  list's blank space, the board's empty space or the messages pane left it open. The Mac fixed the
//  same thing for its pop-out in ADEV-829; the rule is now one shared one (`DetailPanelOutsideTap`):
//  a tap (not a drag) outside the panel closes it, unless that tap opened or closed a task itself.

import XCTest
@testable import Astrid_App

final class iPadDetailOutsideTapTests: XCTestCase {

    /// The panel docked trailing on an 11" iPad in landscape.
    private let panel = CGRect(x: 760, y: 60, width: 420, height: 740)

    // MARK: - Where the tap lands

    func testADEV860_tapOnTheListBesideThePanelCloses() {
        XCTAssertTrue(DetailPanelOutsideTap.isOutsideTap(down: CGPoint(x: 300, y: 400),
                                                         up: CGPoint(x: 302, y: 401),
                                                         panel: panel,
                                                         slop: DetailPanelOutsideTap.touchSlop))
    }

    func testADEV860_tapInsideThePanelKeepsItOpen() {
        XCTAssertFalse(DetailPanelOutsideTap.isOutsideTap(down: CGPoint(x: 900, y: 400),
                                                          up: CGPoint(x: 900, y: 400),
                                                          panel: panel,
                                                          slop: DetailPanelOutsideTap.touchSlop))
    }

    func testADEV860_aScrollOrDragIsNotATap() {
        // Scrolling the list beside the open task must not close it.
        XCTAssertFalse(DetailPanelOutsideTap.isOutsideTap(down: CGPoint(x: 300, y: 400),
                                                          up: CGPoint(x: 300, y: 340),
                                                          panel: panel,
                                                          slop: DetailPanelOutsideTap.touchSlop))
    }

    func testADEV860_aTouchThatEndsInThePanelKeepsItOpen() {
        XCTAssertFalse(DetailPanelOutsideTap.isOutsideTap(down: CGPoint(x: panel.minX - 2, y: 400),
                                                          up: CGPoint(x: panel.minX + 2, y: 400),
                                                          panel: panel,
                                                          slop: DetailPanelOutsideTap.touchSlop))
    }

    func testADEV860_noMeasuredPanelNeverCloses() {
        XCTAssertFalse(DetailPanelOutsideTap.isOutsideTap(down: .zero, up: .zero, panel: nil,
                                                          slop: DetailPanelOutsideTap.touchSlop))
        XCTAssertFalse(DetailPanelOutsideTap.isOutsideTap(down: .zero, up: .zero, panel: .zero,
                                                          slop: DetailPanelOutsideTap.touchSlop))
    }

    // MARK: - What the tap did to the selection

    func testADEV860_tapThatLeftTheTaskOpenClosesIt() {
        XCTAssertTrue(DetailPanelOutsideTap.closes(before: "a", after: "a"))
    }

    func testADEV860_tapOnAnotherRowOpensThatRowInstead() {
        XCTAssertFalse(DetailPanelOutsideTap.closes(before: "a", after: "b"))
    }

    func testADEV860_tapOnTheOpenRowAlreadyClosedIt() {
        XCTAssertFalse(DetailPanelOutsideTap.closes(before: "a", after: nil))
    }

    func testADEV860_nothingOpenHasNothingToClose() {
        XCTAssertFalse(DetailPanelOutsideTap.closes(before: nil, after: nil))
    }

    // MARK: - When it watches

    func testADEV860_fullScreenHasNoOutside() {
        XCTAssertTrue(DetailPanelOutsideTap.isActive(hasOpenTask: true, isFullScreen: false))
        XCTAssertFalse(DetailPanelOutsideTap.isActive(hasOpenTask: true, isFullScreen: true))
        XCTAssertFalse(DetailPanelOutsideTap.isActive(hasOpenTask: false, isFullScreen: false))
    }

    /// The Mac's pop-out reads the same rule, with its own (pointer) slop.
    func testADEV860_macPopoutSharesTheRule() {
        let card = CGRect(x: 600, y: 80, width: 380, height: 500)
        XCTAssertTrue(DetailPanelOutsideTap.isOutsideTap(down: CGPoint(x: 200, y: 300),
                                                         up: CGPoint(x: 203, y: 300), panel: card,
                                                         slop: DetailPanelOutsideTap.pointerSlop))
        XCTAssertFalse(DetailPanelOutsideTap.isOutsideTap(down: CGPoint(x: 200, y: 300),
                                                          up: CGPoint(x: 206, y: 300), panel: card,
                                                          slop: DetailPanelOutsideTap.pointerSlop))
        XCTAssertTrue(DetailPanelOutsideTap.closes(before: Set(["a"]), after: Set(["a"])))
        XCTAssertFalse(DetailPanelOutsideTap.closes(before: Set(["a", "b"]), after: Set(["a", "b"])))
    }
}
