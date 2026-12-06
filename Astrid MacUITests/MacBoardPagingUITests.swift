//  MacBoardPagingUITests.swift
//  ADEV-585: the board pages sideways in the real app, not only in the paging rule's unit tests.
//
//  Jon, 2026-12-05, on a build whose rule tests all passed: "I try to swipe and it just doesn't
//  do anything. cannot scroll, cannot swipe, cannot use left, right arrows." The rule was right;
//  the scroll view never moved. This drives the run's fixture board and watches its columns.

import XCTest

final class MacBoardPagingUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testWheelAndArrowKeysPageTheBoard_ADEV585() throws {
        guard let board = UITestSessionResource.fixtures?.lists.board else {
            throw XCTSkip("Needs a per-run account with a board — run `npm run test:mac:ui`, which mints one.")
        }
        let app = MacUITestLaunch.makeApp(signedIn: true)
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "sidebar.myTasks").firstMatch
            .waitForExistence(timeout: 45), "the signed-in shell")
        let row = app.staticTexts[board.name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the fixture board in the sidebar")
        row.click()
        app.activate()
        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Board View"].click()

        let window = app.windows.firstMatch
        let first = app.staticTexts["Waiting"].firstMatch
        let last = app.staticTexts["Done"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 15), "the board's columns")
        guard last.frame.maxX > window.frame.maxX else {
            throw XCTSkip("The whole board fits this screen, so there is nothing to page.")
        }
        let restingX = first.frame.minX

        window.scroll(byDeltaX: -120, deltaY: 0)
        try waitUntil("a push right brings the last column into view") { last.frame.maxX <= window.frame.maxX }
        XCTAssertLessThan(first.frame.minX, restingX, "the first column moved off to the left")

        window.scroll(byDeltaX: 120, deltaY: 0)
        try waitUntil("a push left brings the first column back") { abs(first.frame.minX - restingX) < 1 }

        window.typeKey(.rightArrow, modifierFlags: [])
        try waitUntil("→ pages right") { last.frame.maxX <= window.frame.maxX }
        window.typeKey(.leftArrow, modifierFlags: [])
        try waitUntil("← pages left") { abs(first.frame.minX - restingX) < 1 }
    }

    @MainActor
    private func waitUntil(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let shot = XCTAttachment(screenshot: XCUIApplication().windows.firstMatch.screenshot())
        shot.name = what
        shot.lifetime = .keepAlways
        add(shot)
        throw UITestFailure("Timed out waiting: \(what)")
    }
}
