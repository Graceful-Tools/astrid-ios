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
    // MARK: - ADEV-585: page like the web board

    /// Jon, 2026-12-05, on build 1596: "the web is really great. I push right on the mouse wheel
    /// and I see the board views on the right ... see the board view on web and reproduce on the
    /// mac app." The web pages the wide board one screenful per wheel push or swipe (astrid-web
    /// `lib/board-page-scroll.ts`, ADEV-287). These are its cases.
    func testPagesLikeTheWebBoard_ADEV585() {
        let cols: [CGFloat] = [0, 300, 600, 900, 1200, 1500]
        XCTAssertEqual(BoardPageRule.target(columnLefts: cols, offset: 0, width: 650, direction: 1, minOffset: 0, maxOffset: 900),
                       600, "pages forward by the columns that fit")
        XCTAssertEqual(BoardPageRule.target(columnLefts: cols, offset: 900, width: 650, direction: -1, minOffset: 0, maxOffset: 900),
                       300, "pages back by the columns that fit")
        XCTAssertEqual(BoardPageRule.target(columnLefts: cols, offset: 600, width: 650, direction: 1, minOffset: 0, maxOffset: 900),
                       900, "clamps to the far end")
        XCTAssertEqual(BoardPageRule.target(columnLefts: cols, offset: 0, width: 650, direction: -1, minOffset: 0, maxOffset: 900),
                       0, "clamps to the first column")
        XCTAssertEqual(BoardPageRule.target(columnLefts: cols, offset: 0, width: 200, direction: 1, minOffset: 0, maxOffset: 900),
                       300, "a page narrower than a column still moves one column")
        XCTAssertEqual(BoardPageRule.target(columnLefts: [-20, 272, 564], offset: -20, width: 400, direction: -1, minOffset: -20, maxOffset: 500),
                       -20, "the content margin is the first stop")
    }

    /// One wheel push or swipe is one page, as on the web: the rest of its events, inertia
    /// included, are swallowed until the stream has been quiet for 120ms. Vertical scrolling is
    /// left to the card lists.
    func testOneWheelPushIsOnePage_ADEV585() {
        var pager = BoardWheelPager()
        XCTAssertEqual(pager.handle(deltaX: -10, deltaY: 0, precise: true, at: 0), .page(1),
                       "AppKit's negative deltaX scrolls toward the columns on the right")
        XCTAssertEqual(pager.handle(deltaX: -30, deltaY: 0, precise: true, at: 0.05), .swallow, "same push")
        XCTAssertEqual(pager.handle(deltaX: -8, deltaY: 0, precise: true, at: 0.15), .swallow, "inertia")
        XCTAssertEqual(pager.handle(deltaX: 10, deltaY: 0, precise: true, at: 0.4), .page(-1), "a new push, back left")
        XCTAssertEqual(pager.handle(deltaX: 1, deltaY: -12, precise: true, at: 1), .pass, "vertical belongs to the cards")
        XCTAssertEqual(pager.handle(deltaX: -1, deltaY: 0, precise: false, at: 2), .page(1),
                       "one notch of a mouse's tilt wheel is a line, not a pixel")
        XCTAssertEqual(pager.handle(deltaX: -2, deltaY: 0, precise: true, at: 3), .swallow, "a 2pt twitch does nothing")
    }

    /// Jon, on the build that paged through SwiftUI's `ScrollPosition`: "I try to swipe and it
    /// just doesn't do anything." The pager now drives the board's NSScrollView, which runs under
    /// the sidebar: its leading inset is the sidebar plus the gutter. A page is the board in view
    /// between the insets, and every stop rests a column on the gutter, clear of the sidebar.
    func testMeasuresTheScrollViewThatRunsUnderTheSidebar_ADEV585() {
        // Ten 280pt columns 12pt apart (2908pt) in a 1100pt window, a 144pt sidebar, 20pt gutters.
        let span = BoardScrollSpan(clipOriginX: -164, clipWidth: 1100, documentWidth: 2908,
                                   leadingInset: 164, trailingInset: 20)
        XCTAssertEqual(span.min, -164, "the first column rests beside the sidebar")
        XCTAssertEqual(span.max, 1828, "the last column rests at the trailing gutter")
        XCTAssertEqual(span.width, 916, "the sidebar's part of the scroll view is not part of a page")
        let lefts = span.columnLefts(stride: 292, count: 10)
        XCTAssertEqual(Array(lefts.prefix(3)), [-164, 128, 420])
        XCTAssertEqual(BoardPageRule.target(columnLefts: lefts, offset: -164, width: span.width, direction: 1,
                                            minOffset: span.min, maxOffset: span.max),
                       712, "three columns fit, so a page is three columns")
        XCTAssertEqual(BoardScrollSpan(clipOriginX: -164, clipWidth: 1100, documentWidth: 800,
                                       leadingInset: 164, trailingInset: 20).max,
                       -164, "a board that fits has no room to scroll")
    }

    /// Fingers back on the trackpad start a new push, even inside the last one's inertia.
    func testATrackpadBeganPhaseStartsANewPush_ADEV585() {
        var pager = BoardWheelPager()
        XCTAssertEqual(pager.handle(deltaX: -10, deltaY: 0, precise: true, at: 0), .page(1))
        XCTAssertEqual(pager.handle(deltaX: -6, deltaY: 0, precise: true, at: 0.05), .swallow, "inertia")
        XCTAssertEqual(pager.handle(deltaX: 0, deltaY: 0, precise: true, startsGesture: true, at: 0.1), .pass,
                       "the began event carries no movement")
        XCTAssertEqual(pager.handle(deltaX: -10, deltaY: 0, precise: true, at: 0.12), .page(1), "a second swipe pages again")
        pager.cancel()
        XCTAssertEqual(pager.handle(deltaX: -10, deltaY: 0, precise: true, at: 0.13), .page(1),
                       "a page that could not move leaves the push free to try again, not swallowed")
    }

    /// ← and → page the board; with a modifier they belong to the menus.
    func testArrowKeysPage_ADEV585() {
        XCTAssertEqual(BoardArrowKey.direction(keyCode: 124, modifiers: [.function, .numericPad]), 1)
        XCTAssertEqual(BoardArrowKey.direction(keyCode: 123, modifiers: [.function, .numericPad]), -1)
        XCTAssertNil(BoardArrowKey.direction(keyCode: 124, modifiers: [.command, .function]))
        XCTAssertNil(BoardArrowKey.direction(keyCode: 125, modifiers: []), "↓ is not sideways")
    }
}
#endif
