//  MacMessagesStayAtBottomUITests.swift
//  Messages open at the newest line and stay there until the reader scrolls up (ADEV-1576), as on
//  iPhone (`MessagesStayAtBottomUITests`). The Mac draws no pictures in Messages; what changes the
//  height here is the line that says Astrid is answering.

import XCTest

final class MacMessagesStayAtBottomUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    @MainActor
    func test_ADEV1576_opensAtTheNewestLineAndStaysThere() throws {
        openMessages(answeringAfter: 6)
        attach("opened")
        XCTAssertTrue(isInView(line("The newest message")), "Messages opened away from the newest line")
        Thread.sleep(forTimeInterval: 8)
        attach("answering")
        XCTAssertTrue(isInView(line("The newest message")), "the answering line covered the newest message")
    }

    @MainActor
    func test_ADEV1576_loadingEarlierMessagesKeepsThePlace() throws {
        openMessages(answeringAfter: 600)
        let earlier = app.buttons["Load earlier messages"].firstMatch
        let anchor = line("The newest message").exists ? line("The newest message") : line("Message 1")
        for _ in 0..<12 where !(earlier.exists && earlier.isHittable) {
            (anchor.exists ? anchor : app.textFields.firstMatch).hover()
            messages.scroll(byDeltaX: 0, deltaY: 600)
        }
        XCTAssertTrue(earlier.isHittable, "never reached the top")
        earlier.click()
        Thread.sleep(forTimeInterval: 2)
        attach("earlier messages loaded")
        XCTAssertFalse(isInView(line("The newest message")), "loading older messages threw the reader to the newest")
        XCTAssertTrue(isInView(line("Message 1")), "the line being read left the window")
    }

    // MARK: -

    @MainActor
    private func openMessages(answeringAfter seconds: Int) {
        app = MacUITestLaunch.makeApp(arguments: ["-uiTestMessages=\(seconds)", "-uiTestOffline"])
        app.launch()
        XCTAssertTrue(MacUITestLaunch.enterShell(app).exists, "the shell never appeared")
        app.descendants(matching: .any).matching(identifier: "sidebar.myTasks").firstMatch.click()
        app.activate()
        XCTAssertTrue(line("Message 1").waitForExistence(timeout: 10) || line("Message 30").exists,
                      "the conversation never appeared")
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    private var messages: XCUIElement {
        app.scrollViews.containing(NSPredicate(format: "value BEGINSWITH 'Message ' OR label BEGINSWITH 'Message '")).firstMatch
    }

    @MainActor
    private func line(_ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", text, text)).firstMatch
    }

    /// Inside the conversation's own scroll view, not merely in the tree.
    @MainActor
    private func isInView(_ element: XCUIElement) -> Bool {
        guard element.exists, messages.exists else { return false }
        return messages.frame.insetBy(dx: 0, dy: -1).contains(element.frame)
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
