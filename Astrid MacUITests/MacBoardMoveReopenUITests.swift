//  MacBoardMoveReopenUITests.swift
//  ADEV-833: "[mac] task details overlay doesn't land in correct location after board move. it
//  should close task details, move card, open task details in right location." On the running Mac
//  app's board: open a card's details, complete the card from its menu, and the details close,
//  then open again right beside the card in Done.

import XCTest

final class MacBoardMoveReopenUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTheDetailsReopenBesideTheMovedCard_ADEV833() throws {
        guard let board = UITestSessionResource.fixtures?.lists.board else {
            throw XCTSkip("Needs a per-run account with a board — run `npm run test:mac:ui`, which mints one.")
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let id = try UITestAPI.createTask(titled: "ADEV-833 card \(stamp)", inList: board.id).id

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

        let card = app.descendants(matching: .any).matching(identifier: "board.card.\(id)").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the new card on the board")
        let startX = card.frame.minX

        card.click()
        let popout = app.descendants(matching: .any).matching(identifier: "taskDetail.popout").firstMatch
        XCTAssertTrue(popout.waitForExistence(timeout: 10), "a click opens the details beside the card")
        try waitUntil("the details sit beside the card") { Self.beside(popout.frame, card.frame) }
        attachWindow(app, "details open beside the card")

        card.rightClick()
        let complete = app.menuItems["Complete"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 5), "the card menu's Complete")
        complete.click()

        // The card leaves its column; the details close while it moves, then open beside it again.
        try waitUntil("the card moves into Done", timeout: 15) {
            card.exists && abs(card.frame.minX - startX) > 1
        }
        try waitUntil("the details open again beside the moved card", timeout: 15) {
            popout.exists && Self.beside(popout.frame, card.frame)
        }
        // ADEV-846: the details open only once the board has stopped shifting, so the board does
        // not slide on from under them. A moment later both are where they were, still together.
        let reopenedAt = (panel: popout.frame, card: card.frame)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(card.frame.minX, reopenedAt.card.minX, accuracy: 1,
                       "the board had stopped shifting before the details reopened (ADEV-846)")
        XCTAssertTrue(Self.beside(popout.frame, card.frame), "still beside the card once all is still")
        XCTAssertEqual(popout.frame.minX, reopenedAt.panel.minX, accuracy: 1, "the details did not move")
        attachWindow(app, "details beside the card in Done")
    }

    /// The pop-out touches the card on one side, and the card's middle is level with the pop-out.
    private static func beside(_ panel: CGRect, _ card: CGRect) -> Bool {
        let reach: CGFloat = 24
        let touches = abs(panel.minX - card.maxX) <= reach || abs(card.minX - panel.maxX) <= reach
        return touches && card.midY >= panel.minY && card.midY <= panel.maxY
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
