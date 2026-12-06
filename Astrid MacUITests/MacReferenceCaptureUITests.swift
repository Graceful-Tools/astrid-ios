//  MacReferenceCaptureUITests.swift
//  Reference screenshots of the Mac app for the Windows design-parity work (ADEV-556).
//
//  Not a test of behaviour: it drives the signed-in app to five screens, once in Light and once in
//  Dark, and attaches one screenshot per screen named `mac-<screen>-<theme>`, the names the
//  Windows set pairs with. `npm run capture:mac-reference` runs it under the per-run account (never
//  a real person's lists) and exports the PNGs. Without a session it skips, so the ordinary gates
//  never run it.
//
//  The theme is forced per launch with `-themeMode <light|dark>`, which only touches the
//  re-identified `.uitest` copy's defaults (see `mac-uitest-identity.sh`), never a machine-wide
//  setting. A screen that cannot be reached is attached as `mac-missing-<screen>-<theme>` with
//  the reason, and the other screens still run.

import AppKit
import XCTest

final class MacReferenceCaptureUITests: XCTestCase {

    private var fixtures: UITestFixtures!

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard let fixtures = UITestSessionResource.fixtures else {
            throw XCTSkip("The captures need a per-run account — run `npm run capture:mac-reference`, which mints one.")
        }
        self.fixtures = fixtures
    }

    @MainActor
    func testCaptureLight() throws { try capture(theme: "light") }

    @MainActor
    func testCaptureDark() throws { try capture(theme: "dark") }

    // MARK: - The five screens

    @MainActor
    private func capture(theme: String) throws {
        // A task with a priority, so the detail shows more than a title.
        let selected = fixtures.tasks.classic.first { $0.completed != true } ?? fixtures.tasks.classic.first
        let app = try launchSignedIn(theme: theme, selecting: selected?.id)
        note(app, theme: theme)

        attempt("list-rows", theme, app) {
            try self.openList(app, named: self.fixtures.lists.main.name)
            _ = try self.element(app, "taskDetail.title", timeout: 30)
            self.settle()
        }

        attempt("sidebar", theme, app) {
            app.typeKey(.escape, modifierFlags: [])
            try self.openList(app, named: self.fixtures.lists.main.name)
            self.settle()
        }

        if let board = fixtures.lists.board {
            attempt("board", theme, app) {
                try self.openList(app, named: board.name)
                app.typeKey("2", modifierFlags: .command)   // View ▸ Board
                // The Inbox card: its column is the leading one, so it is on screen at the
                // capture's window width. The Doing column can sit past the right edge.
                let card = self.fixtures.tasks["boardInbox"]?.title ?? "UITEST Board — inbox card"
                try self.waitForText(app, card, "the board's Inbox card")
                try self.click(app.staticTexts[card].firstMatch, "the board's Inbox card")
                _ = try self.element(app, "taskDetail.title", timeout: 20)
                self.settle()
            }

            if let projectId = board.projectId {
                attempt("project-board", theme, app) {
                    app.typeKey(.escape, modifierFlags: [])
                    let header = try self.element(app, "sidebar.project.\(projectId)", timeout: 15)
                    try self.click(header, "the project's sidebar header")
                    _ = try self.element(app, "projectBoard", timeout: 20)
                    self.settle()
                }

                attempt("project-goals", theme, app) {
                    let header = try self.element(app, "sidebar.project.\(projectId)", timeout: 10)
                    guard header.isHittable else { throw UITestFailure("The project's sidebar header is not hittable") }
                    header.rightClick()
                    try self.click(try self.element(app, "sidebar.project.edit", timeout: 5), "Edit Project")
                    _ = try self.element(app, "projectGoals.addGoal", timeout: 15)
                    self.settle()
                }
                app.typeKey(.escape, modifierFlags: [])
            }
        } else {
            missing("board", theme, app, reason: "the run's seeder made no board list")
        }

        attempt("settings", theme, app, window: {
            app.windows.containing(.any, identifier: "settings.textSize").firstMatch
        }) {
            // ⌘, — the gear is a `SettingsLink`, whose identifier XCUITest does not see.
            app.typeKey(",", modifierFlags: .command)
            _ = try self.element(app, "settings.textSize", timeout: 15)
            self.settle()
        }
    }

    // MARK: - Helpers

    /// Run `reach`, then attach the screen as `mac-<screen>-<theme>`; on a failure attach what was
    /// on screen as `mac-missing-…` with the reason, and carry on.
    @MainActor
    private func attempt(_ screen: String, _ theme: String, _ app: XCUIApplication,
                         window: (() -> XCUIElement)? = nil, reach: () throws -> Void) {
        do {
            try reach()
            let target = window?() ?? app.windows.firstMatch
            attach(target.exists ? target.screenshot() : XCUIScreen.main.screenshot(),
                   name: "mac-\(screen)-\(theme)")
        } catch {
            missing(screen, theme, app, reason: "\(error)")
        }
    }

    @MainActor
    private func missing(_ screen: String, _ theme: String, _ app: XCUIApplication, reason: String) {
        print("ADEV-556: could not capture \(screen) (\(theme)): \(reason)")
        let window = app.windows.firstMatch
        attach(window.exists ? window.screenshot() : XCUIScreen.main.screenshot(),
               name: "mac-missing-\(screen)-\(theme)")
        let text = XCTAttachment(string: reason)
        text.name = "mac-missing-\(screen)-\(theme)-reason"
        text.lifetime = .keepAlways
        add(text)
    }

    /// The window's size and the screen's scale, for the closing comment.
    @MainActor
    private func note(_ app: XCUIApplication, theme: String) {
        let frame = app.windows.firstMatch.frame
        let scale = NSScreen.main?.backingScaleFactor ?? 0
        let text = XCTAttachment(string: "window \(Int(frame.width))x\(Int(frame.height)) pt, scale \(scale)")
        text.name = "mac-window-\(theme)"
        text.lifetime = .keepAlways
        add(text)
    }

    private func attach(_ screenshot: XCUIScreenshot, name: String) {
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Let animations and avatars finish before the shot. A capture, not an assertion, so a short
    /// fixed pause is the honest tool here.
    private func settle() { Thread.sleep(forTimeInterval: 1.5) }

    @MainActor
    private func launchSignedIn(theme: String, selecting taskId: String?) throws -> XCUIApplication {
        // Settings reopens on the last tab used; pin it to General, the hub's first section.
        var args = ["-themeMode", theme, "-macSettingsTab", "general"]
        if let taskId { args.append("-uiTestSelectTask=\(taskId)") }
        let app = MacUITestLaunch.makeApp(arguments: args, signedIn: true)
        app.launch()
        let myTasks = app.descendants(matching: .any).matching(identifier: "sidebar.myTasks").firstMatch
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline && !myTasks.exists {
            if app.buttons["login.passkey"].exists {
                throw UITestFailure("The app showed the sign-in screen although the run was handed a session")
            }
            _ = myTasks.waitForExistence(timeout: 2)
        }
        guard myTasks.exists else { throw UITestFailure("The signed-in shell never appeared") }
        return app
    }

    @MainActor
    private func openList(_ app: XCUIApplication, named name: String) throws {
        try waitForText(app, name, "the list \"\(name)\" in the sidebar")
        try click(app.staticTexts[name].firstMatch, "the list \"\(name)\" in the sidebar")
        app.activate()
    }

    /// A click on something off screen is an XCTest failure that ends the whole test, which loses
    /// every screen after it. Thrown instead, `attempt` records that one screen as missing.
    @MainActor
    private func click(_ element: XCUIElement, _ what: String) throws {
        guard element.isHittable else { throw UITestFailure("\(what) is not hittable (off screen?)") }
        element.click()
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String,
                         timeout: TimeInterval = 15) throws -> XCUIElement {
        let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        guard match.waitForExistence(timeout: timeout) else {
            throw UITestFailure("No element \"\(identifier)\" within \(Int(timeout))s")
        }
        return match
    }

    @MainActor
    private func waitForText(_ app: XCUIApplication, _ text: String, _ what: String,
                             timeout: TimeInterval = 30) throws {
        guard app.staticTexts[text].firstMatch.waitForExistence(timeout: timeout) else {
            throw UITestFailure("Timed out after \(Int(timeout))s waiting for \(what)")
        }
    }
}
