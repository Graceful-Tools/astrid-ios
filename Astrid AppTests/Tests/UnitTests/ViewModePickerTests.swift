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

    /// ADEV-1024: two views → a button that switches to the OTHER one, never a dropdown.
    func testADEV1024_TwoOptionsToggleToTheOtherView() {
        let listAndMessages = viewModeOptions(hasBoard: false, includesMessages: true)
        XCTAssertEqual(viewModeSwitchPresentation(options: listAndMessages, current: .list), .toggle(to: .messages))
        XCTAssertEqual(viewModeSwitchPresentation(options: listAndMessages, current: .messages), .toggle(to: .list))

        let listAndBoard = viewModeOptions(hasBoard: true, includesMessages: false)
        XCTAssertEqual(viewModeSwitchPresentation(options: listAndBoard, current: .list), .toggle(to: .board))
        XCTAssertEqual(viewModeSwitchPresentation(options: listAndBoard, current: .board), .toggle(to: .list))
        // A board just turned off while showing it: the toggle leads back to List.
        XCTAssertEqual(viewModeSwitchPresentation(options: listAndMessages, current: .board), .toggle(to: .list))
    }

    /// ADEV-1024: three views (a list with a board) keep the dropdown; one view draws nothing.
    func testADEV1024_ThreeOptionsMenuOneOptionHidden() {
        let all = viewModeOptions(hasBoard: true, includesMessages: true)
        XCTAssertEqual(viewModeSwitchPresentation(options: all, current: .board), .menu([.list, .board, .messages]))
        XCTAssertEqual(viewModeSwitchPresentation(options: viewModeOptions(hasBoard: false, includesMessages: false),
                                                  current: .list), .hidden)
        XCTAssertEqual(viewModeSwitchPresentation(options: [HeaderToggleSegment](), current: .list), .hidden)
    }
}
