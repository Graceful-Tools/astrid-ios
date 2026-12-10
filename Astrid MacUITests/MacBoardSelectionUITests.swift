//  MacBoardSelectionUITests.swift
//  ADEV-749: on the running Mac app's board, ⌘-click picks a card, Shift+click extends the
//  selection down its column, and ⌘-click takes one back out — what the person sees selected.

import XCTest

final class MacBoardSelectionUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testShiftAndCommandClickExtendTheBoardSelection_ADEV749() throws {
        guard let board = UITestSessionResource.fixtures?.lists.board else {
            throw XCTSkip("Needs a per-run account with a board — run `npm run test:mac:ui`, which mints one.")
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let ids = try (1...3).map { try UITestAPI.createTask(titled: "ADEV-749 card \($0) \(stamp)", inList: board.id).id }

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

        let cards = ids.map { app.descendants(matching: .any).matching(identifier: "board.card.\($0)").firstMatch }
        for card in cards { XCTAssertTrue(card.waitForExistence(timeout: 30), "the new cards on the board") }

        // The three new cards share a column; which one is drawn first is the board's order.
        let ordered = cards.sorted { $0.frame.minY < $1.frame.minY }
        guard Set(ordered.map { Int($0.frame.minX) }).count == 1 else {
            throw UITestFailure("The three new cards are not in one column")
        }

        XCUIElement.perform(withKeyModifiers: .command) { ordered[0].click() }
        try waitUntil("⌘-click selects the first card") { ordered[0].isSelected }

        XCUIElement.perform(withKeyModifiers: .shift) { ordered[2].click() }
        try waitUntil("Shift+click selects the range down the column") { ordered.allSatisfy(\.isSelected) }
        attachWindow(app, "three cards selected")

        XCUIElement.perform(withKeyModifiers: .command) { ordered[1].click() }
        try waitUntil("⌘-click takes the middle card out") {
            ordered[0].isSelected && !ordered[1].isSelected && ordered[2].isSelected
        }
    }

    @MainActor
    private func attachWindow(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func waitUntil(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        attachWindow(XCUIApplication(), what)
        throw UITestFailure("Timed out waiting: \(what)")
    }
}
