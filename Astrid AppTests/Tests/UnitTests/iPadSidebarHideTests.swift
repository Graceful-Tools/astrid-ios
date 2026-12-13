//  iPadSidebarHideTests.swift
//  ADEV-879: on iPad the list picker could not be hidden in list view; in 3-column its hamburger
//  was wired to nothing. ADEV-880: revealed over a full-screen board (as a project's board often
//  is) the picker was a 40% drawer, wider than the 28% pane a list shows it in, and only the
//  board's full-screen button could hide it.
//
//  The rule now: in 3-column the hamburger hides and shows the picker's pane, in list and board
//  view alike, for a list and a project alike. Wherever the picker is revealed as a drawer
//  instead, it is the width the pane would be in that layout.

import XCTest
@testable import Astrid_App

final class iPadSidebarHideTests: XCTestCase {

    private let width: CGFloat = 1194   // iPad Pro 11" landscape

    /// ADEV-879: a hidden picker gives its width to the list, and the list is all that is left.
    func testHiddenPickerPaneCostsNoWidthADEV879() {
        let shown = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: false,
                                          boardFullScreen: false)
        let hidden = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: false,
                                           boardFullScreen: false, sidebarHidden: true)
        XCTAssertGreaterThan(shown.sidebar, 0)
        XCTAssertEqual(hidden.sidebar, 0)
        XCTAssertEqual(hidden.list, width, accuracy: 0.5)
    }

    /// ADEV-879: in 3-column the hamburger toggles the pane, in list view and on a board.
    func testThreeColumnHamburgerTogglesThePaneADEV879() {
        XCTAssertEqual(iPadPaneLayout.menuAction(columns: 3, boardFullScreen: false), .togglePane)
    }

    /// Where the picker has no pane of its own the hamburger still opens the drawer.
    func testDrawerLayoutsKeepTheDrawer() {
        XCTAssertEqual(iPadPaneLayout.menuAction(columns: 2, boardFullScreen: false), .openDrawer)
        XCTAssertEqual(iPadPaneLayout.menuAction(columns: 3, boardFullScreen: true), .openDrawer)
    }

    /// ADEV-880: revealed over a full-screen board in 3-column, the picker is the pane's width.
    func testThreeColumnDrawerIsThePanesWidthADEV880() {
        let pane = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: false,
                                         boardFullScreen: false).sidebar
        XCTAssertEqual(iPadPaneLayout.pickerWidth(total: width, columns: 3), pane, accuracy: 0.5)
    }

    /// A hidden pane never strands the lists: the hamburger still brings them back.
    func testHiddenPaneIsAlwaysReachable() {
        for fullScreen in [true, false] {
            let panes = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true,
                                              boardFullScreen: fullScreen, sidebarHidden: true)
            XCTAssertEqual(panes.sidebar, 0)
            XCTAssertNotNil(iPadPaneLayout.menuAction(columns: 3, boardFullScreen: fullScreen))
        }
    }

    /// Full-screen details fill what the picker leaves; a hidden picker leaves the window.
    func testFullScreenDetailFillsTheWindowWhenThePickerIsHidden() {
        XCTAssertEqual(iPadPaneLayout.detailWidth(total: width, columns: 3, showsMessages: false,
                                                  isFullScreen: true, sidebarHidden: true),
                       width, accuracy: 0.5)
    }
}
