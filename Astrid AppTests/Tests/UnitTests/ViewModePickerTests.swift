//  ViewModePickerTests.swift
//  ADEV-901: the header's view-mode control rotated through three states, its icon naming the
//  NEXT view, so it never said where you were. It is a dropdown now — List, Board, Messages, each
//  with its icon — and the header shows the view you are in.

import XCTest
@testable import Astrid_App

final class ViewModePickerTests: XCTestCase {

    /// The dropdown offers the views in one order: List, Board, Messages (ADEV-901).
    func testOffersListBoardMessagesInOrderADEV901() {
        XCTAssertEqual(viewModeOptions(hasBoard: true, includesMessages: true), [.list, .board, .messages])
    }

    /// No board, no Board; messages pinned beside the list, no Messages.
    func testOffersOnlyTheViewsThisListHas() {
        XCTAssertEqual(viewModeOptions(hasBoard: false, includesMessages: true), [.list, .messages])
        XCTAssertEqual(viewModeOptions(hasBoard: true, includesMessages: false), [.list, .board])
        XCTAssertEqual(viewModeOptions(hasBoard: false, includesMessages: false), [.list])
    }

    /// Each view has its own icon, and the header shows the current view's (ADEV-901).
    func testEachViewHasItsOwnIconADEV901() {
        let icons = [HeaderToggleSegment.list, .board, .messages].map(\.symbolName)
        XCTAssertEqual(Set(icons).count, 3)
        XCTAssertEqual(HeaderToggleSegment.board.symbolName, "rectangle.split.3x1")
    }

    /// Jon, 2026-12-14: "Remove text from all states. Show icon only." The header button draws the
    /// current view's icon alone — no name, no chevron — in every state (ADEV-901).
    func testHeaderShowsTheCurrentViewsIconOnlyADEV901() {
        for mode in [HeaderToggleSegment.list, .board, .messages] {
            XCTAssertEqual(mode.headerLabelSymbols, [mode.symbolName], "\(mode)")
        }
    }
}
