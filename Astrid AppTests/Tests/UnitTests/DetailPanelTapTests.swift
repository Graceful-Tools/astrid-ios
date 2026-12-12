//  DetailPanelTapTests.swift
//  Regression guard for ADEV-861 — "[ipad] open / close task details open/close board tasks etc in
//  Project view should all work just like list view. make sure to reuse how it works."
//
//  A list's rows and board cards opened the iPad detail panel and closed it when tapped again. A
//  project's rows pushed a full-screen detail instead, and its cards opened the panel but never
//  closed it on a second tap, never outlined the open card and placed the panel as for a list.
//  Both views now ask the one rule, `DetailPanelTap`, what a tap on a task does.

import XCTest
@testable import Astrid_App

final class DetailPanelTapTests: XCTestCase {

    func testADEV861_tapOpensTheTappedTaskInThePanel() {
        XCTAssertEqual(DetailPanelTap.outcome(current: nil, tapped: "a",
                                              splitLayout: true, forcePush: false),
                       .panel("a"))
    }

    func testADEV861_tappingTheOpenTaskAgainClosesThePanel() {
        XCTAssertEqual(DetailPanelTap.outcome(current: "a", tapped: "a",
                                              splitLayout: true, forcePush: false),
                       .panel(nil))
    }

    func testADEV861_tappingAnotherTaskSwitchesThePanelToIt() {
        XCTAssertEqual(DetailPanelTap.outcome(current: "a", tapped: "b",
                                              splitLayout: true, forcePush: false),
                       .panel("b"))
    }

    func testADEV861_iPhonePushes() {
        XCTAssertEqual(DetailPanelTap.outcome(current: nil, tapped: "a",
                                              splitLayout: false, forcePush: false),
                       .push)
    }

    func testADEV861_anIPadSetToPushPushes() {
        XCTAssertEqual(DetailPanelTap.outcome(current: "a", tapped: "a",
                                              splitLayout: true, forcePush: true),
                       .push)
    }

    /// The panel selection a tap leaves: the task itself, or nothing when it closed.
    func testADEV861_selectionAfterTapCarriesTheTask() {
        let a = Task(id: "a", title: "A")
        XCTAssertEqual(DetailPanelTap.selection(after: .panel("a"), tapped: a)?.id, "a")
        XCTAssertNil(DetailPanelTap.selection(after: .panel(nil), tapped: a))
    }

    /// ADEV-869 — "Project board view should work exactly like list board view!": a project's
    /// board goes full screen as a list's board does (ADEV-861 had kept it out, with no control).
    /// A list view of either never loses its picker.
    func testADEV869_aProjectBoardGoesFullScreenLikeAListBoard() {
        let project = ProjectViewRule.selectionId(for: "p1")
        XCTAssertTrue(iPadPaneLayout.isBoardFullScreen(flag: true, viewMode: .board, selectionId: "list-1"))
        XCTAssertTrue(iPadPaneLayout.isBoardFullScreen(flag: true, viewMode: .board, selectionId: project))
        XCTAssertFalse(iPadPaneLayout.isBoardFullScreen(flag: true, viewMode: .list, selectionId: "list-1"))
        XCTAssertFalse(iPadPaneLayout.isBoardFullScreen(flag: true, viewMode: .list, selectionId: project))
        XCTAssertFalse(iPadPaneLayout.isBoardFullScreen(flag: false, viewMode: .board, selectionId: project))
    }
}
