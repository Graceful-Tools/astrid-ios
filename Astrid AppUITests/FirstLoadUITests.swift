import XCTest

/// Signed in, nothing cached, the server out of reach: My Tasks said "You're all caught up!"
/// (ADEV-1326). In the running app, against an address nothing answers.
final class FirstLoadUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func test_ADEV1326_aFirstLaunchThatCannotReachTheServerSaysSo() throws {
        // Signing in needs the server once. The second launch then opens a cache of its own: signed
        // in, with nothing on the device.
        let online = UITestLaunch.makeApp()
        online.launch()
        try UITestLaunch.skipUnlessSignedIn(online)
        XCTAssertNotNil(UITestLaunch.waitForFirstVisibleRow(online, timeout: 30), "never signed in")
        online.terminate()

        let app = UITestLaunch.makeApp(offline: true)
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)

        let failed = app.descendants(matching: .any).matching(identifier: "emptyState.loadFailed").firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 40), "the app never said it could not load")
        attach(app, "could not load")
        XCTAssertFalse(caughtUp(app).exists, "it claims there is nothing to do")

        // Still out of reach: trying again ends in the same place, not in "all caught up".
        let retry = app.buttons["Retry"].firstMatch
        XCTAssertLessThan(retry.frame.minY - failed.frame.maxY, 120, "Retry is nowhere near what it is about")
        retry.tap()
        XCTAssertTrue(failed.waitForExistence(timeout: 40), "trying again never finished")
        XCTAssertFalse(caughtUp(app).exists)
    }

    /// With no account there is nothing to load, so an empty list is just empty.
    @MainActor
    func test_ADEV1326_withoutAnAccountAnEmptyListIsStillAllCaughtUp() throws {
        let app = XCUIApplication()
        app.launchArguments = [UITestLaunch.flag, UITestLaunch.offlineArgument] + UITestLaunch.englishArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        XCTAssertTrue(local.waitForExistence(timeout: 20), "no welcome screen")
        local.tap()
        XCTAssertTrue(caughtUp(app).waitForExistence(timeout: 20), "an empty local account should be caught up")
    }

    @MainActor
    private func caughtUp(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "all caught up")).firstMatch
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
