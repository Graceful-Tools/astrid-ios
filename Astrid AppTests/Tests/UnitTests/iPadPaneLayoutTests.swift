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
                                                       listId: "list-1"),
                          "\(columns)-column list view must show list messages")
        }
    }

    // MARK: board keeps its messages, and the pane can be hidden (AITD-485)

    /// The board used to lose the pane, and the iPad rotator has no messages step — so a board
    /// had no route to its messages at all.
    func testAITD485_boardKeepsTheMessagesPaneBesideIt() {
        for columns in [2, 3] {
            XCTAssertTrue(iPadPaneLayout.showsMessages(columns: columns, viewMode: .board,
                                                       listId: "list-1"))
        }
    }

    /// Beside a board the pane is a fixed narrow column, so the board's columns get the width.
    func testAITD485_messagesBesideABoardAreNarrowerThanBesideAList() {
        let list = iPadPaneLayout.widths(total: 1366, columns: 3, showsMessages: true)
        let board = iPadPaneLayout.widths(total: 1366, columns: 3, showsMessages: true,
                                          besideBoard: true)
        XCTAssertEqual(board.messages, iPadPaneLayout.messagesWidthBesideBoard)
        XCTAssertLessThan(board.messages, list.messages)
        XCTAssertEqual(board.sidebar + board.list + board.messages, 1366, accuracy: 0.001)
    }

    /// ADEV-1130: hidden, the pane takes no room at all; its button is in the header.
    func testADEV_1130HiddenMessagesTakeNoRoom() {
        for columns in [2, 3] {
            for besideBoard in [false, true] {
                let panes = iPadPaneLayout.widths(total: 1024, columns: columns, showsMessages: true,
                                                  messagesHidden: true,
                                                  besideBoard: besideBoard)
                XCTAssertEqual(panes.messages, 0)
                XCTAssertEqual(panes.sidebar + panes.list + panes.messages, 1024, accuracy: 0.001)
            }
        }
    }

    /// Hiding the pane is not a way to lose the list picker or summon a pane that isn't there.
    func testAITD485_hidingChangesNothingWhereThereIsNoMessagesPane() {
        XCTAssertEqual(iPadPaneLayout.widths(total: 1024, columns: 3, showsMessages: false,
                                             messagesHidden: true),
                       iPadPaneLayout.widths(total: 1024, columns: 3, showsMessages: false))
    }

    /// A task must never open into a hidden pane, or into the narrow column beside a board.
    func testAITD485_detailKeepsAUsableWidthOverAHiddenPaneOrABoard() {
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
                                                        listId: listId),
                           "\(listId) has no chat channel")
        }
        XCTAssertTrue(iPadPaneLayout.showsMessages(columns: 3, viewMode: .list,
                                                   listId: "my-tasks"),
                      "My Tasks has a virtual channel")
        XCTAssertFalse(iPadPaneLayout.showsMessages(columns: 3, viewMode: .list,
                                                    listId: nil))
    }

    /// ADEV-1344: someone else's copy-only list has no messages, so no pane beside it or its board.
    func testADEV1344_aListWithoutMessagesForThisPersonHasNoPane() {
        for columns in [2, 3] {
            for mode in [HeaderToggleSegment.list, .board] {
                XCTAssertFalse(iPadPaneLayout.showsMessages(columns: columns, viewMode: mode,
                                                            listId: "list-1", hasMessages: false))
            }
        }
    }

    // MARK: widths

    /// Every pane in view has to add up to the screen, or a column gets clipped off the edge.
    func testPanesFillExactlyTheAvailableWidth() {
        for columns in [2, 3] {
            for messages in [true, false] {
                let panes = iPadPaneLayout.widths(total: width, columns: columns,
                                                  showsMessages: messages)
                XCTAssertEqual(panes.sidebar + panes.list + panes.messages, width, accuracy: 0.5,
                               "\(columns)-column, messages=\(messages) does not fill the width")
            }
        }
    }

    /// 3 column is the only one that spends width on a permanently visible list picker; in
    /// 2 column the picker is the sliding drawer, so it takes no room.
    func testOnlyThreeColumnReservesTheListPicker() {
        XCTAssertGreaterThan(iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true).sidebar, 0)
        XCTAssertEqual(iPadPaneLayout.widths(total: width, columns: 2, showsMessages: true).sidebar, 0)
    }

    /// "Task details appearing over list messages" — the detail panel is exactly as wide as the
    /// messages pane it covers, so opening a task never hides the task list you are working in.
    func testDetailPanelExactlyCoversTheMessagesPane() {
        for columns in [2, 3] {
            let panes = iPadPaneLayout.widths(total: width, columns: columns, showsMessages: true)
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
            let panes = iPadPaneLayout.widths(total: width, columns: columns, showsMessages: true)
            XCTAssertGreaterThanOrEqual(panes.list, panes.messages,
                                        "\(columns)-column: messages must not outgrow the list")
        }
    }

    // MARK: the picker is always reachable (AITD-388)

    /// 3-column has the picker's pane; 2-column spends no width on it, so the drawer is the picker.
    /// A layout with neither would leave no way back to the lists.
    func testThePickerIsAPaneOrADrawerNeverNeither() {
        for columns in [2, 3] {
            let panes = iPadPaneLayout.widths(total: width, columns: columns, showsMessages: false)
            XCTAssertEqual(iPadPaneLayout.showsSlidingPicker(columns: columns), panes.sidebar == 0,
                           "\(columns)-column")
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
    /// lays the pane out with garbage. Includes a tiny window.
    func testADEV_447PaneDimensionsStayFiniteAndNonNegative() {
        let totals: [CGFloat] = [0, -1, -800, 10, .nan, .infinity, -.infinity]
        for total in totals {
            for columns in [2, 3] {
                for (hidden, beside) in [(false, false), (true, false), (false, true)] {
                    let panes = iPadPaneLayout.widths(total: total, columns: columns,
                                                      showsMessages: true,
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
            let safe = iPadPaneLayout.frameDimension(total)
            XCTAssertTrue(safe.isFinite && safe >= 0, "frameDimension(\(total))")
        }
    }

    /// The panes still add up to the window when it is a real size: clamping must not change a
    /// normal layout.
    func testADEV_447ClampingLeavesANormalWindowAlone() {
        let panes = iPadPaneLayout.widths(total: width, columns: 3, showsMessages: true)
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
        let panes = iPadPaneLayout.widths(total: width, columns: 2, showsMessages: true)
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

    func testADEV_877TheDrawerOpensToTheFold() {
        XCTAssertEqual(iPadPaneLayout.pickerWidth(total: width, columns: 2), width / 2, accuracy: 0.001)
    }

    /// The card runs nearer the screen edge in 2 columns; 3 columns keep their margin.
    func testADEV_877TwoColumnDetailsSitNearerTheScreenEdge() {
        XCTAssertLessThan(iPadPaneLayout.detailEdgeMargin(columns: 2), iPadPaneLayout.detailEdgeMargin(columns: 3))
        XCTAssertEqual(iPadPaneLayout.detailEdgeMargin(columns: 3), 8)
    }
}
