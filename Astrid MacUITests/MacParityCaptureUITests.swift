//  MacParityCaptureUITests.swift
//  The Mac app and desktop web, the same screen in the same window (ADEV-1018).
//  `npm run parity:check -- --only mac`; the iPhone and iPad half is `WebParityCaptureUITests`.
//
//  Each screen is captured twice, signed in as one per-run account with one set of seeded data:
//  in the native app, then as the web in the app's Debug-only web view, which fills the same
//  window. Each capture is attached as `parity-<screen>-app` or `parity-<screen>-web`, the names
//  `scripts/parity-compose.swift` pairs. The window only, never the whole screen.
//
//  Nothing here asserts that the two look alike: a difference is a finding to look at, not a test
//  failure. A test fails only when it could not reach the screen it was asked to capture.

import XCTest

final class MacParityCaptureUITests: XCTestCase {

    // Single tokens (`-flag=value`): macOS can take a bare value for a file to open and launch
    // with no window (`MacUITestArgs`). Must match `WebKeyboardCheck`.
    static let urlArgument = "-keyboardCheckURL"
    static let themeArgument = "-keyboardCheckTheme"
    static let fullBleedArgument = "-keyboardCheckFullBleed"
    static let urlIdentifier = "keyboardCheck.url"

    /// Long enough for avatars and the web's fonts to land, so a capture is the screen at rest.
    private let settle: TimeInterval = 2.5

    private var fixtures: UITestFixtures!

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard UITestSessionResource.parityCheck else {
            throw XCTSkip("Only under `npm run parity:check`, which needs a live web server (ADEV-1018).")
        }
        guard let fixtures = UITestSessionResource.fixtures else {
            throw UITestFailure("The parity check minted no fixture ids — it needs a per-run account.")
        }
        self.fixtures = fixtures
    }

    // MARK: - Screens

    @MainActor
    func testADEV1018_list() throws {
        let task = try openTask()
        let list = fixtures.lists.main
        eachVariant { variant in
            let screen = variant.screen("list")
            let native = try openNative(variant)
            try openList(native, named: list.name, showing: task.title)
            finish(native, "\(screen)-app")

            let web = try openWeb("/lists/\(list.id)", variant, waitingFor: task.title)
            finish(web, "\(screen)-web")
        }
    }

    /// A list with no tasks: Astrid and what she says about it.
    @MainActor
    func testADEV1018_emptyList() throws {
        guard let list = fixtures.lists.empty else {
            throw UITestFailure("The run seeded no empty list (lists.empty fixture)")
        }
        // `empty.personal`, and en.json `emptyState.personal`.
        let words = "Ready to capture your thoughts? Tap add a task to create your first task!"
        eachVariant { variant in
            let screen = variant.screen("empty")
            let native = try openNative(variant)
            try openList(native, named: list.name, showing: words)
            finish(native, "\(screen)-app")

            let web = try openWeb("/lists/\(list.id)", variant, waitingFor: words)
            finish(web, "\(screen)-web")
        }
    }

    @MainActor
    func testADEV1018_taskDetails() throws {
        let task = try openTask()
        let list = fixtures.lists.main
        eachVariant { variant in
            let screen = variant.screen("details")
            // XCUITest cannot click a macOS List row, so the launch selects it.
            let native = try openNative(variant, selecting: task.id)
            try openList(native, named: list.name, showing: task.title)
            guard element(native, "taskDetail.title").waitForExistence(timeout: 30) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's task details for \"\(task.title)\" never opened")
            }
            finish(native, "\(screen)-app")

            let web = try openWeb("/lists/\(list.id)?task=\(task.id)", variant, waitingFor: task.title)
            if !commentComposer(web).waitForExistence(timeout: 6) {
                web.webViews.staticTexts[task.title].firstMatch.click()
                guard commentComposer(web).waitForExistence(timeout: 10) else {
                    capture(web, "\(screen)-web-unreached")
                    throw UITestFailure("The web's task details for \"\(task.title)\" never opened")
                }
            }
            finish(web, "\(screen)-web")
        }
    }

    /// The run's seeded project board. Both clients open it as a list the first time, so each is
    /// switched to the board the way a person would: ⌘2 in the app, the header's button on web.
    @MainActor
    func testADEV1018_projectBoard() throws {
        guard let board = fixtures.lists.board, let card = fixtures.tasks["boardInbox"] else {
            throw UITestFailure("The run seeded no project board (lists.board / boardInbox fixtures)")
        }
        eachVariant { variant in
            let screen = variant.screen("board")
            let native = try openNative(variant)
            try openList(native, named: board.name, showing: card.title)
            native.typeKey("2", modifierFlags: .command)   // View ▸ Board
            guard element(native, "board.card.\(card.id)").waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app never switched \"\(board.name)\" to its board")
            }
            finish(native, "\(screen)-app")

            let web = try openWeb("/lists/\(board.id)", variant, waitingFor: card.title)
            // The header's one switch (en.json `viewRotator`): it offers the list once the board shows.
            let showBoard = web.webViews.buttons["Show board"].firstMatch
            if showBoard.waitForExistence(timeout: 5) { showBoard.click() }
            guard web.webViews.buttons["Show list"].firstMatch.waitForExistence(timeout: 20) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web never switched \"\(board.name)\" to its board")
            }
            finish(web, "\(screen)-web")
        }
    }

    /// Everything due to this account, across lists: the page each client opens on.
    @MainActor
    func testADEV1018_myTasks() throws {
        let task = try openTask()
        eachVariant { variant in
            let screen = variant.screen("mytasks")
            let native = try openNative(variant)
            element(native, "sidebar.myTasks").click()
            // Only My Tasks has its filter button, so a list left open cannot pass for it.
            guard element(native, "myTasks.filterButton").waitForExistence(timeout: 20),
                  native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 30) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's My Tasks never showed \"\(task.title)\"")
            }
            finish(native, "\(screen)-app")

            let web = try openWeb("/", variant, waitingFor: task.title)
            finish(web, "\(screen)-web")
        }
    }

    /// Quick add holding a title that has not been added.
    @MainActor
    func testADEV1018_quickAdd() throws {
        let task = try openTask()
        let list = fixtures.lists.main
        eachVariant { variant in
            let screen = variant.screen("quickadd")
            let native = try openNative(variant)
            try openList(native, named: list.name, showing: task.title)
            guard draft(in: element(native, "tasks.quickAdd")) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's quick add never held \"\(quickAddDraft)\"")
            }
            finish(native, "\(screen)-app")

            let web = try openWeb("/lists/\(list.id)", variant, waitingFor: task.title)
            // "Add a task to <list>", or "Add task" where the column is narrow.
            let field = web.webViews.textViews
                .matching(NSPredicate(format: "placeholderValue BEGINSWITH %@ AND placeholderValue CONTAINS %@",
                                      "Add", "task")).firstMatch
            guard draft(in: field) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's quick add never held \"\(quickAddDraft)\"")
            }
            finish(web, "\(screen)-web")
        }
    }

    // MARK: - Steps

    /// The iPhone and iPad half types the same words.
    private let quickAddDraft = "Buy oat milk"

    /// Type the draft into quick add, without Return, and wait until the field holds it.
    @MainActor
    private func draft(in field: XCUIElement) -> Bool {
        guard field.waitForExistence(timeout: 15), field.isHittable else { return false }
        field.click()
        field.typeText(quickAddDraft)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, (field.value as? String) != quickAddDraft {
            Thread.sleep(forTimeInterval: 0.25)
        }
        return (field.value as? String) == quickAddDraft
    }

    /// Run `body` once per theme. One that cannot reach its screen is recorded and the next runs.
    @MainActor
    private func eachVariant(_ body: (ParityVariant) throws -> Void) {
        for variant in ParityVariant.requested where !variant.landscape {
            do {
                try body(variant)
            } catch {
                XCTFail("\(variant.screen("variant")): \(error)")
            }
        }
    }

    @MainActor
    private func openNative(_ variant: ParityVariant, selecting taskId: String? = nil) throws -> XCUIApplication {
        var arguments = ["-themeMode", variant.theme]
        if let taskId { arguments.append("-uiTestSelectTask=\(taskId)") }
        let app = MacUITestLaunch.makeApp(arguments: arguments, signedIn: true)
        app.launch()
        guard element(app, "sidebar.myTasks").waitForExistence(timeout: 45) else {
            capture(app, "native-no-shell")
            throw UITestFailure("The signed-in shell never appeared")
        }
        return app
    }

    @MainActor
    private func openList(_ app: XCUIApplication, named name: String, showing text: String) throws {
        let row = app.staticTexts[name].firstMatch
        guard row.waitForExistence(timeout: 30), row.isHittable else {
            capture(app, "native-no-list-row")
            throw UITestFailure("The sidebar shows no row for \"\(name)\"")
        }
        row.click()
        app.activate()
        guard app.staticTexts[text].firstMatch.waitForExistence(timeout: 30) else {
            capture(app, "native-no-task")
            throw UITestFailure("\"\(name)\" never showed \"\(text)\"")
        }
    }

    @MainActor
    private func openWeb(_ path: String, _ variant: ParityVariant,
                         waitingFor text: String) throws -> XCUIApplication {
        let app = MacUITestLaunch.makeApp(arguments: ["\(Self.urlArgument)=\(path)",
                                                      "\(Self.themeArgument)=\(variant.theme)",
                                                      Self.fullBleedArgument], signedIn: true)
        app.launch()
        guard app.webViews.firstMatch.waitForExistence(timeout: 20) else {
            capture(app, "web-no-web-view")
            throw UITestFailure("The parity check's web view did not appear — is this a Debug build?")
        }
        guard app.webViews.staticTexts[text].firstMatch.waitForExistence(timeout: 30) else {
            capture(app, "web-page-did-not-load")
            let line = element(app, Self.urlIdentifier)
            throw UITestFailure("\(path) never showed \"\(text)\" (page says: \"\(line.exists ? "\(line.value ?? line.label)" : "nothing")\")")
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
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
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

    @MainActor
    private func finish(_ app: XCUIApplication, _ name: String) {
        capture(app, name)
        app.terminate()
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: settle)
        add(MacWindowEvidence.attachment(of: app, name: "parity-\(name)"))
    }
}
