//  iPadSidebarHideTests.swift
//  ADEV-879: on iPad the list picker could not be hidden in list view; in 3-column its hamburger
//  was wired to nothing.
//
//  The rule now: in 3-column the hamburger hides and shows the picker's pane, in list and board
//  view alike, for a list and a project alike. That made the board's own full-screen button a
//  second way to do the same thing, and ADEV-1159 removed it.

import XCTest
@testable import Astrid_App

final class iPadSidebarHideTests: XCTestCase {

    private let width: CGFloat = 1194   // iPad Pro 11" landscape

    /// ADEV-879: a hidden picker gives its width to the list, and the list is all that is left.
    func testHiddenPickerPaneCostsNoWidthADEV879() {
        let shown = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: false)
        let hidden = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: false,
                                           sidebarHidden: true)
        XCTAssertGreaterThan(shown.sidebar, 0)
        XCTAssertEqual(hidden.sidebar, 0)
        XCTAssertEqual(hidden.list, width, accuracy: 0.5)
    }

    /// ADEV-879: in 3-column the hamburger toggles the pane, in list view and on a board.
    func testThreeColumnHamburgerTogglesThePaneADEV879() {
        XCTAssertEqual(iPadPaneLayout.menuAction(columns: 3), .togglePane)
    }

    /// Where the picker has no pane of its own the hamburger still opens the drawer.
    func testDrawerLayoutsKeepTheDrawer() {
        XCTAssertEqual(iPadPaneLayout.menuAction(columns: 2), .openDrawer)
    }

    /// ADEV-1159: with the board's full-screen button gone, hiding the picker and the messages
    /// still gives a board the whole window, and the hamburger brings the picker back.
    func testADEV1159_hidingBothPanesGivesTheBoardTheWindow() {
        let panes = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true,
                                          messagesHidden: true, besideBoard: true, sidebarHidden: true)
        XCTAssertEqual(panes, iPadPaneLayout.Panes(sidebar: 0, list: width, messages: 0))
        XCTAssertEqual(iPadPaneLayout.menuAction(columns: 3), .togglePane)
    }

    /// Full-screen details fill what the picker leaves; a hidden picker leaves the window.
    func testFullScreenDetailFillsTheWindowWhenThePickerIsHidden() {
        XCTAssertEqual(iPadPaneLayout.detailWidth(total: width, columns: 3, showsMessages: false,
                                                  isFullScreen: true, sidebarHidden: true),
                       width, accuracy: 0.5)
    }
}
