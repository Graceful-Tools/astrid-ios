//  WebParityCaptureUITests.swift
//  The native app and the web, the same screen at the same size (ADEV-1018). `npm run parity:check`.
//
//  Every client should match the iOS experience. This captures each screen twice on one simulator,
//  signed in as one per-run account with one set of seeded data: once in the native app, once as
//  the web app in the app's Debug-only web view (`WebKeyboardCheck`, full bleed, so the page fills
//  the screen the way the app does). Each capture is attached as `parity-<screen>-app` or
//  `parity-<screen>-web`; `scripts/parity-check.sh` exports them and `scripts/parity-compose.swift`
//  puts each pair side by side with a difference image and a score.
//
//  Nothing here asserts that the two look alike: a difference is a finding to look at, not a test
//  failure. A test fails only when it could not reach the screen it was asked to capture.
//
//  Skips in every run but the parity check's: it needs a live web server, and the session plist
//  carries `parityCheck` only when `scripts/parity-check.sh` wrote it.

import XCTest

final class WebParityCaptureUITests: XCTestCase {

    /// Must match `WebKeyboardCheck.urlArgument`.
    static let urlArgument = "-keyboardCheckURL"
    /// Must match `WebKeyboardCheck.fullBleedArgument`.
    static let fullBleedArgument = "-keyboardCheckFullBleed"
    /// Must match `WebKeyboardCheck.urlIdentifier`.
    static let urlIdentifier = "keyboardCheck.url"
    /// Must match `Brand.urlScheme` for the stock app.
    static let urlScheme = "astrid"

    /// Long enough for images, avatars and the web's fonts to land, so a capture is the screen at
    /// rest rather than mid-load.
    private let settle: TimeInterval = 2.5

    private var fixtures: UITestFixtures!

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard UITestSessionResource.parityCheck else {
            throw XCTSkip("Only under `npm run parity:check`, which needs a live web server (ADEV-1018).")
        }
        guard let fixtures = UITestLaunch.fixtures else {
            throw UITestFailure("The parity check minted no fixture ids — it needs a per-run account.")
        }
        self.fixtures = fixtures
    }

    // MARK: - Screens

    @MainActor
    func testADEV1018_list() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        let native = try openNative("\(Self.urlScheme)://lists/\(list.id)")
        guard native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 20) else {
            capture(native, "list-app-unreached")
            throw UITestFailure("The app's list never showed \"\(task.title)\"")
        }
        capture(native, "list-app")
        native.terminate()

        let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
        capture(web, "list-web")
    }

    @MainActor
    func testADEV1018_taskDetails() throws {
        let task = try openTask()

        let native = try openNative("\(Self.urlScheme)://tasks/\(task.id)")
        guard UITestLaunch.waitForTaskDetail(native, timeout: 20) else {
            capture(native, "details-app-unreached")
            throw UITestFailure("The app's task details for \"\(task.title)\" never opened")
        }
        capture(native, "details-app")
        native.terminate()

        let web = try openWeb("/lists/\(fixtures.lists.main.id)?task=\(task.id)", waitingFor: task.title)
        if !commentComposer(web).waitForExistence(timeout: 6) {
            // The phone highlights the row rather than opening it from the URL; tap it as a finger would.
            UITestLaunch.tapCenter(web.webViews.staticTexts[task.title].firstMatch)
            guard commentComposer(web).waitForExistence(timeout: 10) else {
                capture(web, "details-web-unreached")
                throw UITestFailure("The web's task details for \"\(task.title)\" never opened")
            }
        }
        capture(web, "details-web")
    }

    // MARK: - Steps

    /// The native app, signed in, moved to `link` the way a tapped link moves it.
    @MainActor
    private func openNative(_ link: String) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app, timeout: 20) else {
            capture(app, "native-no-task-list")
            throw UITestFailure("The app never showed its task list")
        }
        guard let url = URL(string: link) else { throw UITestFailure("Bad link \(link)") }
        app.open(url)
        return app
    }

    @MainActor
    private func openWeb(_ path: String, waitingFor text: String) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launchArguments += [Self.urlArgument, path, Self.fullBleedArgument]
        app.launch()
        guard app.webViews.firstMatch.waitForExistence(timeout: 20) else {
            capture(app, "web-no-web-view")
            throw UITestFailure("The parity check's web view did not appear — is this a Debug build?")
        }
        guard app.webViews.staticTexts[text].firstMatch.waitForExistence(timeout: 30) else {
            capture(app, "web-page-did-not-load")
            let status = app.staticTexts[Self.urlIdentifier].firstMatch.label
            throw UITestFailure("\(path) never showed \"\(text)\" (page says: \"\(status)\")")
        }
        return app
    }

    private func openTask() throws -> UITestFixtures.TaskRef {
        guard let task = fixtures.tasks.classic.first(where: { $0.completed != true }) else {
            throw UITestFailure("The run seeded no open task")
        }
        return task
    }

    @MainActor
    private func commentComposer(_ app: XCUIApplication) -> XCUIElement {
        app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType == %d OR elementType == %d",
                                  XCUIElement.ElementType.textView.rawValue,
                                  XCUIElement.ElementType.textField.rawValue))
            .matching(NSPredicate(format: "placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                  "comment", "comment"))
            .firstMatch
    }

    /// The whole screen, status bar included on both sides, so the pair lines up pixel for pixel.
    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: settle)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "parity-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
