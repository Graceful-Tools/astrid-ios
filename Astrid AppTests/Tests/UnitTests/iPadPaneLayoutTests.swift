//  iPadPaneLayoutTests.swift
//  Regression tests for Task a34d0163 — "iPad 2 column and iPad 3 column do not perform as
//  advertised".
//
//  The advertised behaviour: 2 column = task list + list messages, with task details appearing
//  OVER the messages; 3 column = list picker + task list + list messages. What shipped had no
//  messages column at all — `showChatPanel` was never set true, so the pane was dead code.
//
//  These pin the layout as a pure function, because the failure was a rule nobody could see:
//  a width table and a "does this pane show here?" decision spread across two view builders.

import XCTest
@testable import Astrid_App

final class iPadPaneLayoutTests: XCTestCase {

    private let width: CGFloat = 1194   // iPad Pro 11" landscape

    // MARK: the messages pane exists at all (the bug)

    /// The whole complaint: a list in list view must show its messages beside it.
    func testListViewShowsMessagesInBothLayouts() {
        for columns in [2, 3] {
            XCTAssertTrue(iPadPaneLayout.showsMessages(columns: columns, viewMode: .list,
                                                       listId: "list-1", boardFullScreen: false),
                          "\(columns)-column list view must show list messages")
        }
    }

    // MARK: board keeps its messages, and the pane can be hidden (AITD-485)

    /// The board used to lose the pane, and the iPad rotator has no messages step — so a board
    /// had no route to its messages at all.
    func testAITD485_boardKeepsTheMessagesPaneBesideIt() {
        for columns in [2, 3] {
            XCTAssertTrue(iPadPaneLayout.showsMessages(columns: columns, viewMode: .board,
                                                       listId: "list-1", boardFullScreen: false))
        }
    }

    /// Beside a board the pane is a fixed narrow column, so the board's columns get the width.
    func testAITD485_messagesBesideABoardAreNarrowerThanBesideAList() {
        let list = iPadPaneLayout.widths(total: 1366, columns: 3, showsMessages: true,
                                         boardFullScreen: false)
        let board = iPadPaneLayout.widths(total: 1366, columns: 3, showsMessages: true,
                                          boardFullScreen: false, besideBoard: true)
        XCTAssertEqual(board.messages, iPadPaneLayout.messagesWidthBesideBoard)
        XCTAssertLessThan(board.messages, list.messages)
        XCTAssertEqual(board.sidebar + board.list + board.messages, 1366, accuracy: 0.001)
    }

    /// Hidden, the pane is a rail holding the show button and the list or board takes the rest.
    func testAITD485_hiddenMessagesCollapseToARail() {
        for columns in [2, 3] {
            for besideBoard in [false, true] {
                let panes = iPadPaneLayout.widths(total: 1024, columns: columns, showsMessages: true,
                                                  boardFullScreen: false, messagesHidden: true,
                                                  besideBoard: besideBoard)
                XCTAssertEqual(panes.messages, iPadPaneLayout.messagesRailWidth)
                XCTAssertEqual(panes.sidebar + panes.list + panes.messages, 1024, accuracy: 0.001)
            }
        }
    }

    /// Hiding the pane is not a way to lose the list picker or summon a pane that isn't there.
    func testAITD485_hidingChangesNothingWhereThereIsNoMessagesPane() {
        XCTAssertEqual(iPadPaneLayout.widths(total: 1024, columns: 3, showsMessages: false,
                                             boardFullScreen: false, messagesHidden: true),
                       iPadPaneLayout.widths(total: 1024, columns: 3, showsMessages: false,
                                             boardFullScreen: false))
        XCTAssertEqual(iPadPaneLayout.widths(total: 1024, columns: 3, showsMessages: true,
                                             boardFullScreen: true, messagesHidden: true).messages, 0)
    }

    /// A task must never open into the rail, or into the narrow column beside a board.
    func testAITD485_detailKeepsAUsableWidthOverARailOrABoard() {
        for columns in [2, 3] {
            let plain = iPadPaneLayout.detailWidth(total: 1024, columns: columns, showsMessages: false)
            XCTAssertEqual(iPadPaneLayout.detailWidth(total: 1024, columns: columns, showsMessages: true,
                                                      messagesHidden: true), plain)
            XCTAssertEqual(iPadPaneLayout.detailWidth(total: 1024, columns: columns, showsMessages: true,
                                                      besideBoard: true), plain)
        }
    }

    /// Virtual lists with no chat channel must not show an empty pane. My Tasks HAS one
    /// (ChatPanelView resolves a virtual channel), so it is the exception that must stay.
    func testOnlyListsWithAChannelShowMessages() {
        for listId in ["search", "shared", "favorites", "settings", "profile"] {
            XCTAssertFalse(iPadPaneLayout.showsMessages(columns: 3, viewMode: .list,
                                                        listId: listId, boardFullScreen: false),
                           "\(listId) has no chat channel")
        }
        XCTAssertTrue(iPadPaneLayout.showsMessages(columns: 3, viewMode: .list,
                                                   listId: "my-tasks", boardFullScreen: false),
                      "My Tasks has a virtual channel")
        XCTAssertFalse(iPadPaneLayout.showsMessages(columns: 3, viewMode: .list,
                                                    listId: nil, boardFullScreen: false))
    }

    // MARK: widths

    /// Every pane in view has to add up to the screen, or a column gets clipped off the edge.
    func testPanesFillExactlyTheAvailableWidth() {
        for columns in [2, 3] {
            for messages in [true, false] {
                let panes = iPadPaneLayout.widths(total: width, columns: columns,
                                                  showsMessages: messages, boardFullScreen: false)
                XCTAssertEqual(panes.sidebar + panes.list + panes.messages, width, accuracy: 0.5,
                               "\(columns)-column, messages=\(messages) does not fill the width")
            }
        }
    }

    /// 3 column is the only one that spends width on a permanently visible list picker; in
    /// 2 column the picker is the sliding drawer, so it takes no room.
    func testOnlyThreeColumnReservesTheListPicker() {
        XCTAssertGreaterThan(iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true,
                                                   boardFullScreen: false).sidebar, 0)
        XCTAssertEqual(iPadPaneLayout.widths(total: width, columns: 2, showsMessages: true,
                                             boardFullScreen: false).sidebar, 0)
    }

    /// "Task details appearing over list messages" — the detail panel is exactly as wide as the
    /// messages pane it covers, so opening a task never hides the task list you are working in.
    func testDetailPanelExactlyCoversTheMessagesPane() {
        for columns in [2, 3] {
            let panes = iPadPaneLayout.widths(total: width, columns: columns, showsMessages: true,
                                              boardFullScreen: false)
            XCTAssertEqual(iPadPaneLayout.detailWidth(total: width, columns: columns,
                                                      showsMessages: true),
                           panes.messages, accuracy: 0.5,
                           "\(columns)-column detail must cover the messages pane exactly")
        }
    }

    /// With no messages pane there is nothing to cover, so the detail falls back to its own
    /// share rather than collapsing to zero.
    func testDetailStillHasWidthWithoutAMessagesPane() {
        for columns in [2, 3] {
            XCTAssertGreaterThan(iPadPaneLayout.detailWidth(total: width, columns: columns,
                                                            showsMessages: false), 0)
        }
    }

    /// The task list never loses its place to the messages pane.
    func testTheTaskListIsNeverNarrowerThanTheMessagesPane() {
        for columns in [2, 3] {
            let panes = iPadPaneLayout.widths(total: width, columns: columns, showsMessages: true,
                                              boardFullScreen: false)
            XCTAssertGreaterThanOrEqual(panes.list, panes.messages,
                                        "\(columns)-column: messages must not outgrow the list")
        }
    }

    // MARK: board full screen (item 4)

    /// Full screen means full screen: no picker, no messages, board takes the window.
    func testFullScreenBoardTakesTheWholeWindow() {
        let panes = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: false,
                                          boardFullScreen: true)
        XCTAssertEqual(panes.list, width, accuracy: 0.5)
        XCTAssertEqual(panes.sidebar, 0)
        XCTAssertEqual(panes.messages, 0)
    }

    /// Full screen is a board affordance — it must not strip the picker off a list view.
    func testFullScreenOnlyAppliesToTheBoard() {
        XCTAssertGreaterThan(iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true,
                                                   boardFullScreen: false).sidebar, 0)
        XCTAssertFalse(iPadPaneLayout.offersFullScreen(viewMode: .list))
        XCTAssertTrue(iPadPaneLayout.offersFullScreen(viewMode: .board))
    }

    /// A full-screen board cannot also be showing messages — belt and braces with the caller.
    func testFullScreenBoardHidesMessages() {
        XCTAssertFalse(iPadPaneLayout.showsMessages(columns: 3, viewMode: .board,
                                                    listId: "list-1", boardFullScreen: true))
    }

    // MARK: the picker is reachable from a full-screen board (AITD-388)

    /// The bug: on 3-column, full screen takes the picker's pane away, and the hamburger in the
    /// header was wired to nothing there ("the sidebar is always visible" — it no longer is), so
    /// a full-screen board had no way back to the lists at all.
    func testFullScreenBoardFallsBackToTheSlidingPicker() {
        XCTAssertTrue(iPadPaneLayout.showsSlidingPicker(columns: 3, boardFullScreen: true),
                      "a full-screen board has no picker pane, so the hamburger must open the drawer")
    }

    /// With the picker pane on screen there is nothing for the hamburger to open — the drawer
    /// would just cover a list of lists with the same list of lists.
    func testThreeColumnWithItsPickerPaneHasNoDrawer() {
        XCTAssertFalse(iPadPaneLayout.showsSlidingPicker(columns: 3, boardFullScreen: false))
    }

    /// 2-column is the behaviour being matched: the drawer IS the picker there, full screen or not.
    func testTwoColumnAlwaysUsesTheSlidingPicker() {
        for fullScreen in [true, false] {
            XCTAssertTrue(iPadPaneLayout.showsSlidingPicker(columns: 2, boardFullScreen: fullScreen),
                          "2-column has no picker pane, so the drawer is the only picker")
        }
    }

    /// The rule that makes the bug impossible to reintroduce: a layout that spends no width on
    /// the picker must offer the drawer. Lists are never unreachable.
    func testWhereverThePickerHasNoPaneTheDrawerStandsIn() {
        for columns in [2, 3] {
            for fullScreen in [true, false] {
                let panes = iPadPaneLayout.widths(total: width, columns: columns,
                                                  showsMessages: false, boardFullScreen: fullScreen)
                if panes.sidebar == 0 {
                    XCTAssertTrue(
                        iPadPaneLayout.showsSlidingPicker(columns: columns,
                                                          boardFullScreen: fullScreen),
                        "\(columns)-column, fullScreen=\(fullScreen): no picker pane and no drawer"
                    )
                }
            }
        }
    }

    // MARK: the rotator must not fight the pane

    /// Where messages are a pane, rotating into "messages" would replace the task list with a
    /// panel already on screen. The shared contract in getHeaderViewToggle already says this —
    /// it withholds .messages from any layout that is not one-column — and the rotator was the
    /// one place ignoring it.
    func testRotatorSkipsMessagesWhereTheyArePinnedBeside() {
        XCTAssertEqual(nextRotatorSegment(after: .list, hasBoard: true, includesMessages: false),
                       .board)
        XCTAssertEqual(nextRotatorSegment(after: .list, hasBoard: false, includesMessages: false),
                       .list, "nothing to rotate to; the caller hides the button")
        XCTAssertEqual(nextRotatorSegment(after: .board, hasBoard: true, includesMessages: false),
                       .list)
    }

    /// One-column keeps the three-way rotation it has always had.
    func testRotatorKeepsMessagesWhenTheyReplaceTheList() {
        XCTAssertEqual(nextRotatorSegment(after: .list, hasBoard: true, includesMessages: true),
                       .messages)
        XCTAssertEqual(nextRotatorSegment(after: .messages, hasBoard: true, includesMessages: true),
                       .board)
        XCTAssertEqual(nextRotatorSegment(after: .messages, hasBoard: false, includesMessages: true),
                       .list)
        XCTAssertEqual(nextRotatorSegment(after: .board, hasBoard: true, includesMessages: true),
                       .list)
    }

    /// The rotator's rule and the header contract must agree about when messages is a step.
    func testRotatorAgreesWithTheSharedHeaderContract() {
        let multiColumn = HeaderViewToggleState(isOneColumn: false, hasProjectBoard: true,
                                                chatAvailable: true, activeView: .list,
                                                isSearching: false)
        XCTAssertFalse(getHeaderViewToggle(multiColumn).segments.contains(.messages),
                       "contract: messages is not a segment on a multi-column layout")
        XCTAssertNotEqual(nextRotatorSegment(after: .list, hasBoard: true, includesMessages: false),
                          .messages)

        let oneColumn = HeaderViewToggleState(isOneColumn: true, hasProjectBoard: true,
                                              chatAvailable: true, activeView: .list,
                                              isSearching: false)
        XCTAssertTrue(getHeaderViewToggle(oneColumn).segments.contains(.messages))
        XCTAssertEqual(nextRotatorSegment(after: .list, hasBoard: true, includesMessages: true),
                       .messages)
    }

    // MARK: transient geometry (ADEV-447, redoing AITD-292)

    /// ADEV-447 / AITD-292: while the keyboard moves or a window resizes, GeometryReader can hand
    /// the layout a zero, negative or non-finite width for a frame. None of that may reach a
    /// `.frame(width:)` — SwiftUI logs "Invalid frame dimension (negative or non-finite)" and
    /// lays the pane out with garbage. Includes a tiny window, where the hidden-messages rail
    /// alone is wider than what is left for the list.
    func testADEV_447PaneDimensionsStayFiniteAndNonNegative() {
        let totals: [CGFloat] = [0, -1, -800, 10, .nan, .infinity, -.infinity]
        for total in totals {
            for columns in [2, 3] {
                for (hidden, beside) in [(false, false), (true, false), (false, true)] {
                    let panes = iPadPaneLayout.widths(total: total, columns: columns,
                                                      showsMessages: true, boardFullScreen: false,
                                                      messagesHidden: hidden, besideBoard: beside)
                    for dimension in [panes.sidebar, panes.list, panes.messages] {
                        XCTAssertTrue(dimension.isFinite, "total=\(total) columns=\(columns) hidden=\(hidden)")
                        XCTAssertGreaterThanOrEqual(dimension, 0, "total=\(total) columns=\(columns) hidden=\(hidden)")
                    }
                    for fullScreen in [false, true] {
                        let detail = iPadPaneLayout.detailWidth(total: total, columns: columns,
                                                                showsMessages: true, isFullScreen: fullScreen,
                                                                messagesHidden: hidden, besideBoard: beside)
                        XCTAssertTrue(detail.isFinite, "total=\(total) columns=\(columns)")
                        XCTAssertGreaterThanOrEqual(detail, 0, "total=\(total) columns=\(columns)")
                    }
                }
            }
            let full = iPadPaneLayout.widths(total: total, columns: 3, showsMessages: false, boardFullScreen: true)
            XCTAssertTrue(full.list.isFinite && full.list >= 0, "full screen, total=\(total)")
            let safe = iPadPaneLayout.frameDimension(total)
            XCTAssertTrue(safe.isFinite && safe >= 0, "frameDimension(\(total))")
        }
    }

    /// The panes still add up to the window when it is a real size: clamping must not change a
    /// normal layout.
    func testADEV_447ClampingLeavesANormalWindowAlone() {
        let panes = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true, boardFullScreen: false)
        XCTAssertEqual(panes.sidebar + panes.list + panes.messages, width, accuracy: 0.001)
        XCTAssertEqual(iPadPaneLayout.frameDimension(width), width)
    }
}

// MARK: - Foldable phones get the iPad split layout (AITD-521)

/// An unfolded foldable iPhone reports the PHONE idiom, so a split gated on `idiom == .pad`
/// left it on the one-column phone layout across a tablet-sized screen. The split now follows the
/// size classes: regular in both directions is a tablet-shaped window whatever the idiom says.
final class SplitLayoutEligibilityTests: XCTestCase {

    func testAnIPadAlwaysSplits() {
        XCTAssertTrue(iPadPaneLayout.usesSplitLayout(isPad: true, horizontalRegular: true, verticalRegular: true))
        // Slide Over / a narrow Stage Manager window: still the iPad layout, which already
        // adapts its own columns to a compact width.
        XCTAssertTrue(iPadPaneLayout.usesSplitLayout(isPad: true, horizontalRegular: false, verticalRegular: true))
    }

    func testAnUnfoldedFoldablePhoneSplits() {
        XCTAssertTrue(iPadPaneLayout.usesSplitLayout(isPad: false, horizontalRegular: true, verticalRegular: true))
    }

    func testAFoldedPhoneStaysOneColumn() {
        XCTAssertFalse(iPadPaneLayout.usesSplitLayout(isPad: false, horizontalRegular: false, verticalRegular: true))
    }

    func testAPlusSizedPhoneInLandscapeStaysOneColumn() {
        // Regular width but COMPACT height: a big phone turned sideways, not a tablet.
        XCTAssertFalse(iPadPaneLayout.usesSplitLayout(isPad: false, horizontalRegular: true, verticalRegular: false))
    }

}

// MARK: - 2 columns line up with a foldable's fold (ADEV-877)

/// Jon chose option 1 on ADEV-877: in 2 columns the task list runs to the fold (the middle of
/// the window), the details card fills the right half, and the list drawer opens wider.
final class ADEV877FoldAlignedTwoColumnTests: XCTestCase {

    private let width: CGFloat = 1_766  // an unfolded Duo-sized window; any width splits the same

    func testADEV_877TaskListEndsAtTheFoldBesideMessages() {
        let panes = iPadPaneLayout.widths(total: width, columns: 2, showsMessages: true, boardFullScreen: false)
        XCTAssertEqual(panes.list, width / 2, accuracy: 0.5)
        XCTAssertEqual(panes.messages, width / 2, accuracy: 0.5)
    }

    func testADEV_877DetailsFillTheRightHalfInTwoColumns() {
        for messages in [true, false] {
            for hidden in [true, false] {
                XCTAssertEqual(iPadPaneLayout.detailWidth(total: width, columns: 2, showsMessages: messages,
                                                          messagesHidden: hidden),
                               width / 2, accuracy: 0.5, "messages=\(messages) hidden=\(hidden)")
            }
        }
    }

    func testADEV_877ThreeColumnsKeepTheirShares() {
        let panes = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true, boardFullScreen: false)
        XCTAssertEqual(panes.sidebar, width * 0.28, accuracy: 0.5)
        XCTAssertEqual(panes.messages, width * 0.72 * 0.45, accuracy: 0.5)
    }

    func testADEV_877TheDrawerOpensToTheFold() {
        XCTAssertEqual(iPadPaneLayout.drawerShare, 0.5)
    }

    /// The card runs nearer the screen edge in 2 columns; 3 columns keep their margin.
    func testADEV_877TwoColumnDetailsSitNearerTheScreenEdge() {
        XCTAssertLessThan(iPadPaneLayout.detailEdgeMargin(columns: 2), iPadPaneLayout.detailEdgeMargin(columns: 3))
        XCTAssertEqual(iPadPaneLayout.detailEdgeMargin(columns: 3), 8)
    }
}
