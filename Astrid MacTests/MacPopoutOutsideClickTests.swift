//  MacPopoutOutsideClickTests.swift
//  Regression guard for ADEV-829 — "[mac] tap outside of the task details pop-over should dismiss
//  the task details popover."
//
//  The pop-out closed on ✕, Escape, a scroll or a list switch, and nothing else: a click on the
//  board's empty space or a list's blank area left it open. The rule is a click (not a drag) that
//  lands outside the card closes it, unless that click opened another task.

#if os(macOS)
import XCTest
@testable import Astrid_Mac

final class MacPopoutOutsideClickTests: XCTestCase {

    private let card = CGRect(x: 600, y: 80, width: 380, height: 500)

    // MARK: - Where the click lands

    func testADEV829_clickOutsideTheCardDismisses() {
        XCTAssertTrue(MacPopoutOutsideClick.isOutsideClick(down: CGPoint(x: 200, y: 300),
                                                           up: CGPoint(x: 201, y: 301), card: card))
    }

    func testADEV829_clickInsideTheCardKeepsItOpen() {
        XCTAssertFalse(MacPopoutOutsideClick.isOutsideClick(down: CGPoint(x: 700, y: 300),
                                                            up: CGPoint(x: 700, y: 300), card: card))
    }

    func testADEV829_aDragIsNotAClick() {
        // A card drag starts outside the pop-out and must not close it (ADEV-833 moves cards).
        XCTAssertFalse(MacPopoutOutsideClick.isOutsideClick(down: CGPoint(x: 200, y: 300),
                                                            up: CGPoint(x: 260, y: 300), card: card))
    }

    func testADEV829_aPressThatEndsInsideTheCardKeepsItOpen() {
        let edge = CGPoint(x: card.minX - 1, y: 300)
        XCTAssertFalse(MacPopoutOutsideClick.isOutsideClick(down: edge,
                                                            up: CGPoint(x: card.minX + 1, y: 300), card: card))
    }

    func testADEV829_noMeasuredCardNeverDismisses() {
        XCTAssertFalse(MacPopoutOutsideClick.isOutsideClick(down: .zero, up: .zero, card: nil))
        XCTAssertFalse(MacPopoutOutsideClick.isOutsideClick(down: .zero, up: .zero, card: .zero))
    }

    // MARK: - What the click did to the selection

    func testADEV829_clickThatLeftTheSelectionAloneCloses() {
        XCTAssertTrue(MacPopoutOutsideClick.closes(before: ["a"], after: ["a"]))
    }

    func testADEV829_clickThatOpenedAnotherTaskKeepsThatTask() {
        XCTAssertFalse(MacPopoutOutsideClick.closes(before: ["a"], after: ["b"]))
    }

    func testADEV829_clickThatAlreadyClosedItHasNothingToDo() {
        XCTAssertFalse(MacPopoutOutsideClick.closes(before: ["a"], after: []))
    }

    func testADEV829_multiSelectionHasNoPopoutToClose() {
        XCTAssertFalse(MacPopoutOutsideClick.closes(before: ["a", "b"], after: ["a", "b"]))
    }
}
#endif
