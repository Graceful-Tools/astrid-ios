//  AgentCredentialsUITests.swift
//  Agents & Connections makes real client credentials and shows them (ADEV-1315). "Make an access
//  key" used to make a pair and show nothing, which no unit test saw: the service call was right.

import XCTest

final class AgentCredentialsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testADEV1315_makingAnAccessKeyShowsIt() throws {
        let app = try openAgents()
        // Exactly "Add": the closed sidebar's "Add List" is in the tree and reads as hittable.
        try tap(app.buttons["Add"].firstMatch, "Add", in: app)
        try tap(button(app, "GitHub Actions"), "GitHub Actions", in: app)
        try tap(app.buttons["credentials.create.githubActions"].firstMatch, "Make an access key", in: app)
        assertCredentialsShown(app)
    }

    /// Needs a server that offers the choice (web's `messages_own_computer` flag).
    @MainActor
    func testADEV1315_theMessagesSetupCreatesCredentials() throws {
        let app = try openAgents()
        let choice = app.descendants(matching: .any).matching(identifier: "agentRow.astrid.ownership").firstMatch
        for _ in 0..<8 where !choice.exists { app.swipeUp() }
        guard choice.exists else { throw XCTSkip("The server does not offer this account the Messages choice") }
        try tap(choice.buttons["I run it"].firstMatch, "I run it", in: app)
        let create = app.buttons["credentials.create.ownComputer"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "step 2 has no way to create credentials")
        try scrollTo(create, "Create client credentials", in: app)
        capture(app, "messages-setup")
        UITestLaunch.tapCenter(create)
        assertCredentialsShown(app)
    }

    /// The row drew Astrid's picture at its full size, behind the words.
    @MainActor
    func testADEV1320_theModelRowsPictureIsAnIcon() throws {
        let app = try openAgents()
        let row = button(app, "Astrid's model")
        try scrollTo(row, "Astrid's model", in: app)
        capture(app, "model-row")
        let picture = row.images.firstMatch
        XCTAssertTrue(picture.exists, "the row has no picture")
        XCTAssertLessThan(picture.frame.width, 40)
        XCTAssertLessThan(picture.frame.height, 40)
    }

    // MARK: - Steps

    @MainActor
    private func openAgents() throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        let menu = app.buttons["taskList.menu"].firstMatch
        if menu.exists, menu.isHittable { menu.tap() }
        Thread.sleep(forTimeInterval: 1)  // the drawer slides; its rows read as hittable before it stops
        try tap(app.buttons["sidebar.settings"].firstMatch, "Settings", in: app)
        try tap(app.descendants(matching: .any).matching(identifier: "settings.agents").firstMatch,
                "Agents & Connections", in: app)
        let row = app.descendants(matching: .any).matching(identifier: "agentRow.claude.ownership").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "Agents & Connections never loaded")
        return app
    }

    @MainActor
    private func assertCredentialsShown(_ app: XCUIApplication) {
        let shown = app.staticTexts["Save these now. The client secret will not be shown again."].firstMatch
        let appeared = shown.waitForExistence(timeout: 20)
        // The pair belongs to this run's throwaway account, but a secret stays out of the picture.
        if !appeared { capture(app, "no-credentials") }
        XCTAssertTrue(appeared, "the credentials were made and never shown")
        XCTAssertTrue(app.staticTexts["Client ID"].exists)
        XCTAssertTrue(app.staticTexts["Client Secret"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "webhook secret")).firstMatch.exists,
                       "there is no webhook secret here to mention")
    }

    @MainActor
    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ name: String, in app: XCUIApplication) throws {
        _ = element.waitForExistence(timeout: 5)
        try scrollTo(element, name, in: app)
        UITestLaunch.tapCenter(element)
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, _ name: String, in app: XCUIApplication) throws {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        guard element.exists, element.isHittable else {
            capture(app, "unreached")
            throw UITestFailure("\(name) never came on screen")
        }
        Thread.sleep(forTimeInterval: 1)  // a tap on a page still scrolling only stops it
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
