//  MacBoardScrollSnapTests.swift
//  ADEV-315: "for mac we should make the left to right scroll on the board view snap to boards
//  like we do on ipad".
//
//  On iPad a sideways swipe moves the board one column and settles on that column's leading
//  edge. The Mac board scrolled freely and stopped wherever the trackpad fling ran out —
//  half a column showing on each side.

#if os(macOS)
import SwiftUI
import XCTest
@testable import Astrid_Mac

final class MacBoardScrollSnapTests: XCTestCase {

    /// The Mac board snaps one column at a time, the rule iPad's multi-column board uses.
    func testMacBoardSnapsColumnByColumn_ADEV315() {
        XCTAssertEqual(MacBoardView.scrollSnap, .byColumn)
        XCTAssertEqual(MacBoardView.scrollSnap, BoardScrollSnap(multiColumn: true),
                       "the Mac shows several columns, so it takes iPad's several-columns rule")
    }

    /// The shared rule itself: several columns on screen → one column per swipe; one column
    /// filling the screen → a page, which is the same distance.
    func testSharedRulePicksColumnOrPage_ADEV315() {
        XCTAssertEqual(BoardScrollSnap(multiColumn: true), .byColumn)
        XCTAssertEqual(BoardScrollSnap(multiColumn: false), .page)
    }
    // MARK: - ADEV-551: the board settles on a column, and both ends stay reachable

    /// Five columns 300pt apart on a board that can scroll 700pt: the stops are the column edges
    /// the board can reach, plus its far end, which is not a column edge.
    func testStopsAreColumnEdgesPlusBothEnds_ADEV551() {
        XCTAssertEqual(BoardSnapRule.stops(minOffset: 0, maxOffset: 700, stride: 300, columnCount: 5),
                       [0, 300, 600, 700])
        XCTAssertEqual(BoardSnapRule.stops(minOffset: -16, maxOffset: 584, stride: 300, columnCount: 5),
                       [-16, 284, 584], "the content margin shifts every stop")
        XCTAssertEqual(BoardSnapRule.stops(minOffset: 0, maxOffset: 0, stride: 300, columnCount: 5), [0],
                       "a board that fits has one stop")
    }

    /// "cannot scroll back to view waiting board": scrolling left from the far end must reach the
    /// first column, and scrolling right must reach the last.
    func testAScrollSettlesOnTheNextStopInItsDirection_ADEV551() {
        let stops = BoardSnapRule.stops(minOffset: 0, maxOffset: 700, stride: 300, columnCount: 5)
        XCTAssertEqual(BoardSnapRule.target(start: 700, end: 640, stops: stops), 600, "back one column")
        XCTAssertEqual(BoardSnapRule.target(start: 300, end: 120, stops: stops), 0, "back to Waiting")
        XCTAssertEqual(BoardSnapRule.target(start: 0, end: 40, stops: stops), 300, "a short flick still moves")
        XCTAssertEqual(BoardSnapRule.target(start: 600, end: 650, stops: stops), 700, "forward to the far end")
        XCTAssertEqual(BoardSnapRule.target(start: 0, end: 520, stops: stops), 600, "a long fling keeps its momentum")
        XCTAssertEqual(BoardSnapRule.target(start: 300, end: 302, stops: stops), 300, "a nudge returns")
        XCTAssertEqual(BoardSnapRule.target(start: 600, end: 600, stops: stops), 600, "already on a stop")
    }

    // MARK: - ADEV-585: one more column on the right, quickly

    /// "cannot quickly shift to show one more column on the right": a quick flick whose momentum
    /// carries it a little past the next column settles on THAT column. The ADEV-551 rule took
    /// the next stop past the rest point, so drifting a few points past 300 jumped to 600.
    func testAQuickFlickPastTheNextColumnSettlesOnIt_ADEV585() {
        let stops = BoardSnapRule.stops(minOffset: 0, maxOffset: 700, stride: 300, columnCount: 5)
        XCTAssertEqual(BoardSnapRule.target(start: 0, end: 330, stops: stops), 300, "one more column, not two")
        XCTAssertEqual(BoardSnapRule.target(start: 0, end: 420, stops: stops), 300, "nearer the next column than the one after")
        XCTAssertEqual(BoardSnapRule.target(start: 300, end: 640, stops: stops), 600, "one more from the second column")
        XCTAssertEqual(BoardSnapRule.target(start: 600, end: 280, stops: stops), 300, "the same going left")
        XCTAssertEqual(BoardSnapRule.target(start: 0, end: 150, stops: stops), 300, "a tie goes the way it moved")
    }

    // MARK: - ADEV-585 (reopened): the swipe right that sprang back

    /// Jon, build 1596: "if they swipe [to see the next column on the right] ... it adjusts to show
    /// the board in the left but the right view is still not visible." A swipe that starts after a
    /// snap reports a brief idle before it has moved. Settling on that blip scrolled the board
    /// back to the column it was on, fighting the swipe, and left the real gesture unsnapped.
    @available(macOS 15, *)
    func testAnIdleBlipBeforeTheSwipeMovesDoesNotSettle_ADEV585() {
        let span = { (x: CGFloat) in BoardScrollSpan(offset: x, min: -20, max: 860) }
        var gesture = BoardSnapGesture()
        XCTAssertNil(gesture.phaseChanged(from: .idle, to: .interacting, span: span(272), stride: 292, columnCount: 6))
        XCTAssertNil(gesture.phaseChanged(from: .interacting, to: .idle, span: span(272), stride: 292, columnCount: 6),
                     "an idle before the board moved is not the end of the swipe")
        XCTAssertNil(gesture.phaseChanged(from: .idle, to: .decelerating, span: span(380), stride: 292, columnCount: 6))
        XCTAssertEqual(gesture.phaseChanged(from: .decelerating, to: .idle, span: span(460), stride: 292, columnCount: 6),
                       564, "the swipe that did move settles one column on, measured from where it began")
    }

    /// The board's own animation, or a column scrolled into view for a moved card, is not a gesture.
    @available(macOS 15, *)
    func testAProgrammaticScrollDoesNotSettle_ADEV585() {
        let span = { (x: CGFloat) in BoardScrollSpan(offset: x, min: -20, max: 860) }
        var gesture = BoardSnapGesture()
        _ = gesture.phaseChanged(from: .idle, to: .interacting, span: span(-20), stride: 292, columnCount: 6)
        _ = gesture.phaseChanged(from: .interacting, to: .idle, span: span(-18), stride: 292, columnCount: 6)
        _ = gesture.phaseChanged(from: .idle, to: .animating, span: span(-18), stride: 292, columnCount: 6)
        XCTAssertNil(gesture.phaseChanged(from: .animating, to: .idle, span: span(564), stride: 292, columnCount: 6))
    }

    /// Every snap landed 20pt short: `contentSize` already counts the content margins, and
    /// `ScrollPosition.scrollTo(x:)` measures from the leading margin, not from `contentOffset`'s
    /// origin. So the board never rested on a stop, and every blip above scrolled it.
    func testOffsetsConvertBetweenGeometryAndScrollPosition_ADEV585() {
        // Six 280pt columns 12pt apart (1740pt) with 20pt margins, in a 900pt window.
        let span = BoardScrollSpan(contentOffset: -20, contentWidth: 1780, containerWidth: 900, leadingInset: 20)
        XCTAssertEqual(span.min, -20)
        XCTAssertEqual(span.max, 860, "the far end the scroll view can actually reach")
        XCTAssertEqual(span.scrollX(for: 272), 292, "scrollTo(x:) lands 20pt left of its argument")
        XCTAssertEqual(BoardScrollSpan(contentOffset: 0, contentWidth: 800, containerWidth: 900, leadingInset: 20).max,
                       -20, "a board that fits has no room to scroll")
    }
}
#endif
