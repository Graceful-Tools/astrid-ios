//  WebParityCaptureUITests.swift
//  The native app and the web, the same screen at the same size (ADEV-1018). `npm run parity:check`.
//
//  Every client should match the iOS experience. This captures each screen twice on one simulator,
//  signed in as one per-run account with one set of seeded data: once in the native app, once as
//  the web app in the app's Debug-only web view (`WebKeyboardCheck`, full bleed, so the page fills
//  the screen the way the app does). Each capture is attached as `parity-<screen>-app` or
//  `parity-<screen>-web`; `scripts/parity-check.sh` exports them and `scripts/parity-compose.swift`
//  puts each pair side by side with a difference image and a score. Screens: list, task details,
//  project board (`--screens` picks some).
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
    /// Must match `WebKeyboardCheck.themeArgument`.
    static let themeArgument = "-keyboardCheckTheme"
    /// The native app's theme setting, `@AppStorage("themeMode")` (`ThemeMode`).
    static let nativeThemeArgument = "-themeMode"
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

    override func tearDown() {
        // The simulator keeps its orientation after the run; leave it as the other UI tests expect.
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    // MARK: - Variants

    /// One theme and one way of holding the device: `ocean`, `light` or `dark`, `-landscape` to
    /// turn it. Both clients default to ocean and keep their own theme setting, ignoring the
    /// system's appearance (the first dark run came out ocean on both sides), so each side is
    /// handed the theme: the app its `themeMode` default, the web its `astrid-theme` storage.
    /// `scripts/parity-check.sh` names them in `TEST_RUNNER_PARITY_VARIANTS`, which reaches this
    /// runner as `PARITY_VARIANTS`; with none, ocean portrait only.
    struct Variant {
        let theme: String
        let landscape: Bool

        static let themes = ["ocean", "light", "dark"]

        /// The capture's screen name: `list` in ocean portrait, else `list-dark`,
        /// `list-landscape`, `list-dark-landscape`, so each variant is its own pair.
        func screen(_ base: String) -> String {
            base + (theme == "ocean" ? "" : "-\(theme)") + (landscape ? "-landscape" : "")
        }

        static func parse(_ list: String?) -> [Variant] {
            let names = (list ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let variants = names.compactMap { name -> Variant? in
                let landscape = name.hasSuffix("-landscape")
                let theme = landscape ? String(name.dropLast("-landscape".count)) : name
                return themes.contains(theme) ? Variant(theme: theme, landscape: landscape) : nil
            }
            return variants.isEmpty ? [Variant(theme: "ocean", landscape: false)] : variants
        }
    }

    /// The variant of the screen being captured; `openNative` and `openWeb` launch in its theme.
    private var variant = Variant(theme: "ocean", landscape: false)

    /// Run `body` once per variant, the device turned to it first. A variant that cannot reach
    /// its screen is recorded and the next one still runs.
    @MainActor
    private func eachVariant(_ body: (Variant) throws -> Void) {
        for variant in Variant.parse(ProcessInfo.processInfo.environment["PARITY_VARIANTS"]) {
            self.variant = variant
            XCUIDevice.shared.orientation = variant.landscape ? .landscapeLeft : .portrait
            do {
                try body(variant)
            } catch {
                XCTFail("\(variant.screen("variant")): \(error)")
            }
        }
    }

    // MARK: - Screens

    @MainActor
    func testADEV1018_list() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("list")
            let native = try openNative(list: list.id)
            guard native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            settleSidebar(native)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    @MainActor
    func testADEV1018_taskDetails() throws {
        let task = try openTask()

        eachVariant { variant in
            let screen = variant.screen("details")
            let native = try openNative(list: fixtures.lists.main.id)
            guard let row = UITestLaunch.waitForCreatedTask(native, titled: task.title, timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            UITestLaunch.tapCenter(row)
            guard UITestLaunch.waitForTaskDetail(native, timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's task details for \"\(task.title)\" never opened")
            }
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(fixtures.lists.main.id)?task=\(task.id)", waitingFor: task.title)
            if !commentComposer(web).waitForExistence(timeout: 6) {
                // The phone highlights the row rather than opening it from the URL; tap it as a finger would.
                UITestLaunch.tapCenter(web.webViews.staticTexts[task.title].firstMatch)
                guard commentComposer(web).waitForExistence(timeout: 10) else {
                    capture(web, "\(screen)-web-unreached")
                    throw UITestFailure("The web's task details for \"\(task.title)\" never opened")
                }
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The run's seeded project board, opened on its Inbox column. A phone shows one column at a
    /// time and both clients open on Inbox, so the pair compares the same column.
    @MainActor
    func testADEV1018_projectBoard() throws {
        guard let board = fixtures.lists.board, let card = fixtures.tasks["boardInbox"] else {
            throw UITestFailure("The run seeded no project board (lists.board / boardInbox fixtures)")
        }

        eachVariant { variant in
            let screen = variant.screen("board")
            let native = try openNative(list: board.id)
            let title = native.staticTexts.matching(NSPredicate(format: "label == %@", card.title)).firstMatch
            guard title.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's board never showed its Inbox card \"\(card.title)\"")
            }
            settleSidebar(native)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(board.id)", waitingFor: card.title)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    // MARK: - Steps

    /// The native app, signed in, on list `listId`, chosen from the sidebar as a person would.
    /// (`XCUIApplication.open(_:)` with an `astrid://` link left the app on My Tasks in the
    /// first live run, on the iPhone and the iPad alike.)
    @MainActor
    private func openNative(list listId: String) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        // `-key value` lands in UserDefaults' argument domain, which `@AppStorage("themeMode")` reads.
        app.launchArguments += [Self.nativeThemeArgument, variant.theme]
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app, timeout: 20) else {
            capture(app, "native-no-task-list")
            throw UITestFailure("The app never showed its task list")
        }
        // A phone keeps the sidebar behind the menu button, and its rows still read as hittable
        // while hidden (the first iPhone run tapped a task row through one). So, as
        // E2EJourneyUITests does: when the content fills the screen, open the sidebar first.
        if contentIsShowing(app) {
            app.buttons.matching(identifier: "taskList.menu").firstMatch.tap()
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, contentIsShowing(app) { Thread.sleep(forTimeInterval: 0.25) }
        }
        let row = app.descendants(matching: .any).matching(identifier: "sidebar.list.\(listId)").firstMatch
        guard row.waitForExistence(timeout: 10) else {
            capture(app, "native-no-list-row")
            throw UITestFailure("The sidebar has no row for list \(listId)")
        }
        row.tap()
        return app
    }

    /// The task list fills the screen, its menu button at the left edge (the sidebar is hidden).
    @MainActor
    private func contentIsShowing(_ app: XCUIApplication) -> Bool {
        app.buttons.matching(identifier: "taskList.menu").allElementsBoundByIndex
            .contains { $0.isHittable && $0.frame.minX < 40 }
    }

    /// Wait for a sliding sidebar to finish closing over the list, so the capture is the list at
    /// rest. An iPad whose sidebar stays open never meets the condition and waits the 5 seconds out.
    @MainActor
    private func settleSidebar(_ app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !contentIsShowing(app) { Thread.sleep(forTimeInterval: 0.25) }
    }

    @MainActor
    private func openWeb(_ path: String, waitingFor text: String) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launchArguments += [Self.urlArgument, path, Self.fullBleedArgument, Self.themeArgument, variant.theme]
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
