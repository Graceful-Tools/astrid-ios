//  DuoPaneSharesTests.swift
//  ADEV-877: on the unfolded Duo the 3-column split read 28 / 40 / 32 — a narrow list picker and a
//  task list that spilled across the fold. Jon: "should be more like 32, 33, 32". The three panes
//  are near-equal thirds, the picker as wide as the messages pane the task details cover, and the
//  task list the widest by a hair, since it is what you came for.

import XCTest
@testable import Astrid_App

final class DuoPaneSharesTests: XCTestCase {

    /// The unfolded Duo's inner screen in landscape, and an iPad's for good measure.
    private let widths: [CGFloat] = [1426, 1366, 1194]

    func testThreeColumnsAreNearEqualThirds_ADEV877() {
        for total in widths {
            let panes = iPadPaneLayout.widths(total: total, columns: 3, showsMessages: true,
                                              boardFullScreen: false)
            XCTAssertEqual(panes.sidebar / total, 0.32, accuracy: 0.005, "picker at \(total)")
            XCTAssertEqual(panes.messages / total, 0.33, accuracy: 0.01, "messages at \(total)")
            XCTAssertEqual(panes.list / total, 0.35, accuracy: 0.01, "list at \(total)")
            XCTAssertGreaterThanOrEqual(panes.list, panes.messages, "the task list stays the widest")
        }
    }

    /// Task details cover the messages pane exactly, so the detail's leading edge is the task
    /// list's trailing edge — the row's arrow points straight at it.
    func testDetailsCoverTheMessagesPaneEdgeToEdge_ADEV877() {
        for total in widths {
            let panes = iPadPaneLayout.widths(total: total, columns: 3, showsMessages: true,
                                              boardFullScreen: false)
            XCTAssertEqual(iPadPaneLayout.detailWidth(total: total, columns: 3, showsMessages: true),
                           panes.messages, accuracy: 0.001)
        }
    }

    /// The drawer that stands in for the picker over a full-screen board is the pane's width.
    func testTheThreeColumnDrawerIsThePanesWidth_ADEV877() {
        XCTAssertEqual(iPadPaneLayout.pickerWidth(total: 1426, columns: 3), 1426 * 0.32, accuracy: 0.001)
    }
}
