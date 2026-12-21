//  WebKeyboardCheckUITests.swift
//  The WEB app's inputs against the real software keyboard (ADEV-984). `npm run keyboard:check`.
//
//  The app, launched with `-keyboardCheckURL <path>`, shows the web app in a Debug-only WKWebView
//  signed in as this run's account (`WebKeyboardCheck`). Each test opens one input the way a
//  finger does — a coordinate tap — waits for the on-screen keyboard, types, and checks the three
//  things Jon's web bugs broke: the field is still on screen above the keys, the same list (or
//  column, or panel) still shows, and the text arrived where it was typed. A screenshot of each
//  step is attached, kept always, so the run can be looked at as well as read.
//
//  Skips in every run but the keyboard check's: it needs a live web server, and the session plist
//  carries `keyboardCheck` only when `scripts/keyboard-check.sh` wrote it.
//
//  The web's elements are found by what WebKit tells accessibility — placeholders, button labels,
//  the fixture tasks' titles — in English, which `UITestLaunch` sets.

import XCTest

final class WebKeyboardCheckUITests: XCTestCase {

    /// Must match `WebKeyboardCheck.urlArgument`.
    static let urlArgument = "-keyboardCheckURL"
    /// Must match `WebKeyboardCheck.urlIdentifier`.
    static let urlIdentifier = "keyboardCheck.url"
    /// Must match `WebKeyboardCheck.viewportIdentifier`.
    static let viewportIdentifier = "keyboardCheck.viewport"

    /// Letters only: `#` and `@` open the web's pickers, a space can end a hashtag.
    private let typed = "Kbcheck"

    private var fixtures: UITestFixtures!

    override func setUpWithError() throws {
        // Every assertion of a test is worth reading, not only the first that fails.
        continueAfterFailure = true
        guard UITestSessionResource.keyboardCheck else {
            throw XCTSkip("Only under `npm run keyboard:check`, which needs a live web server (ADEV-984).")
        }
        guard let fixtures = UITestLaunch.fixtures else {
            throw UITestFailure("The keyboard check minted no fixture ids — it needs a per-run account.")
        }
        self.fixtures = fixtures
    }

    // MARK: - The five inputs

    @MainActor
    func testADEV984_listQuickAdd() throws {
        let taskTitle = try openTask().title
        let app = try open("/lists/\(fixtures.lists.main.id)", waitingFor: taskTitle)
        let field = try input(app, where: "elementType == %d", XCUIElement.ElementType.textView.rawValue,
                              named: "the list's quick add")
        try check(app, field, named: "list quick add") {
            XCTAssertTrue(self.onScreen(app, app.webViews.staticTexts[self.fixtures.lists.main.name].firstMatch)
                          || app.webViews.staticTexts[taskTitle].exists,
                          "The list no longer shows after typing in its quick add")
        }
    }

    /// "Tapping in task input in project board view in testing board shifts focus to inbox."
    @MainActor
    func testADEV984_boardColumnAddBar() throws {
        guard let board = fixtures.lists.board,
              let doing = fixtures.tasks["boardDoing"], let inbox = fixtures.tasks["boardInbox"] else {
            throw UITestFailure("The run seeded no project board (boardDoing / boardInbox fixtures)")
        }
        let app = try open("/lists/\(board.id)", waitingFor: inbox.title)
        try showView(app, until: "Show list")  // the rotator offers the list once the board shows
        let doingCard = app.webViews.staticTexts[doing.title].firstMatch
        let inboxCard = app.webViews.staticTexts[inbox.title].firstMatch
        _ = inboxCard.waitForExistence(timeout: 10)
        // A phone shows one column at a time and opens on Inbox, and the columns it is not showing
        // may not be in the accessibility tree at all: page to Doing as a finger would, from the
        // empty space under the cards so the swipe never starts a card drag.
        _ = doingCard.waitForExistence(timeout: 3)
        for page in 0..<5 where !onScreen(app, doingCard) {
            let window = app.windows.firstMatch.frame
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: window.width * 0.85, dy: window.height * 0.55))
            let end = start.withOffset(CGVector(dx: -window.width * 0.7, dy: 0))
            start.press(forDuration: 0.05, thenDragTo: end)
            Thread.sleep(forTimeInterval: 0.8)
            attach(app, "board - page \(page + 1)")
            _ = doingCard.waitForExistence(timeout: 2)
        }
        guard onScreen(app, doingCard) else {
            attach(app, "board - Doing column not reached")
            throw UITestFailure("Could not page the board to the Doing column")
        }
        let column = doingCard.frame
        // The add bar of the Doing column: the text area below the Doing card, in its column.
        let bars = app.webViews.textViews.allElementsBoundByIndex.filter {
            $0.frame.maxX > column.minX && $0.frame.minX < column.maxX && $0.frame.minY >= column.maxY
        }
        guard let bar = bars.min(by: { $0.frame.minY < $1.frame.minY }) else {
            attach(app, "board - no add bar in Doing")
            throw UITestFailure("No add bar under the Doing column")
        }
        try check(app, bar, named: "board Doing add bar", column: column) {
            XCTAssertTrue(self.onScreen(app, doingCard),
                          "The Doing column left the screen after tapping its add bar — focus moved to another column")
            XCTAssertEqual(doingCard.frame.midX, column.midX, accuracy: 40,
                           "The board scrolled sideways when the Doing add bar took focus")
            if app.webViews.staticTexts[inbox.title].exists, self.onScreen(app, app.webViews.staticTexts[inbox.title]) {
                // On an iPad both columns fit; on a phone Inbox showing means the board went back to it.
                if app.windows.firstMatch.frame.width < 600 {
                    XCTFail("The board went back to Inbox after tapping the Doing add bar")
                }
            }
        }
    }

    @MainActor
    func testADEV984_commentComposer() throws {
        let app = try openDetails(try openTask())
        let field = try input(app, where: "placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@",
                              "comment", "comment", named: "the comment composer")
        try check(app, field, named: "comment composer") {
            XCTAssertTrue(self.commentComposer(app).exists, "The task closed after typing a comment")
        }
    }

    @MainActor
    func testADEV984_messageComposer() throws {
        let app = try open("/lists/\(fixtures.lists.main.id)", waitingFor: try openTask().title)
        try showView(app, until: "Show list", from: ["Show messages"])
        let field = try input(app, where: "placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@",
                              "Message", "Message", named: "the message composer")
        try check(app, field, named: "message composer") {
            XCTAssertFalse(app.webViews.buttons["Show messages"].exists,
                           "The messages panel closed after typing a message")
        }
    }

    @MainActor
    func testADEV984_taskTitleInDetails() throws {
        let task = try openTask()
        let app = try openDetails(task)
        // The detail's title is the LAST copy of the title on screen (the row comes first, if shown).
        let titles = app.webViews.staticTexts.matching(NSPredicate(format: "label == %@", task.title))
            .allElementsBoundByIndex.filter { onScreen(app, $0) }
        guard let title = titles.last else { throw UITestFailure("The task detail shows no title") }
        attach(app, "task title - before")
        UITestLaunch.tapCenter(title)
        let field = try input(app, where: "value CONTAINS %@", task.title, named: "the task title field",
                              type: .any)
        try check(app, field, named: "task title", tap: false) {
            XCTAssertTrue(self.commentComposer(app).exists, "The task closed after editing its title")
        }
    }

    // MARK: - Steps

    @MainActor
    private func open(_ path: String, waitingFor text: String) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launchArguments += [Self.urlArgument, path]
        app.launch()
        guard app.webViews.firstMatch.waitForExistence(timeout: 20) else {
            attach(app, "no web view")
            throw UITestFailure("The keyboard check's web view did not appear — is this a Debug build?")
        }
        guard app.webViews.staticTexts[text].firstMatch.waitForExistence(timeout: 30) else {
            attach(app, "page did not load")
            // The app writes why a page did not load into its URL line (a failed load, an HTTP
            // error, a blocked navigation), so the failure names the cause.
            let status = app.staticTexts[Self.urlIdentifier].firstMatch.label
            throw UITestFailure("\(path) never showed \"\(text)\" — signed out, or the page did not load (page says: \"\(status)\")")
        }
        return app
    }

    /// Taps the web's view rotator until it offers `target` (the view AFTER the one wanted).
    @MainActor
    private func showView(_ app: XCUIApplication, until target: String,
                          from rotators: [String] = ["Show board", "Show messages", "Show list"]) throws {
        for _ in 0..<3 {
            if app.webViews.buttons[target].exists { return }
            guard let next = rotators.map({ app.webViews.buttons[$0] }).first(where: { $0.exists }) else { break }
            next.tap()
            _ = app.webViews.buttons[target].waitForExistence(timeout: 5)
        }
        guard app.webViews.buttons[target].exists else {
            attach(app, "view rotator")
            throw UITestFailure("The web's view rotator never reached the view before \"\(target)\"")
        }
    }

    @MainActor
    private func input(_ app: XCUIApplication, where format: String, _ args: CVarArg..., named name: String,
                       type: XCUIElement.ElementType = .any) throws -> XCUIElement {
        let predicate = NSPredicate(format: format, argumentArray: args)
        let element = app.webViews.descendants(matching: type)
            .matching(NSPredicate(format: "elementType == %d OR elementType == %d",
                                  XCUIElement.ElementType.textView.rawValue,
                                  XCUIElement.ElementType.textField.rawValue))
            .matching(predicate).firstMatch
        guard element.waitForExistence(timeout: 10) else {
            attach(app, "\(name) not found")
            throw UITestFailure("Could not find \(name)")
        }
        // Below the fold: scroll the page to it the way a person would.
        for _ in 0..<4 where !onScreen(app, element) {
            app.webViews.firstMatch.swipeUp()
        }
        return element
    }

    /// Tap (unless already tapped), wait for the keyboard, type, then check what Jon's bugs broke.
    @MainActor
    private func check(_ app: XCUIApplication, _ field: XCUIElement, named name: String,
                       column: CGRect? = nil, tap: Bool = true,
                       stillShowing: () throws -> Void) throws {
        let before = location(app)
        if tap {
            attach(app, "\(name) - before")
            UITestLaunch.tapCenter(field)
        }
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 10) else {
            attach(app, "\(name) - no keyboard")
            throw UITestFailure("No software keyboard after tapping \(name) — a remembered hardware keyboard? (ADEV-214)")
        }
        Thread.sleep(forTimeInterval: 1.0)  // WebKit scrolls the field into view after the keyboard lands
        attach(app, "\(name) - keyboard up")

        app.typeText(typed)
        Thread.sleep(forTimeInterval: 0.5)
        attach(app, "\(name) - typed")

        // Where the text went: the field holding it, whichever one that turned out to be.
        let holder = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "value CONTAINS %@", typed)).firstMatch
        XCTAssertTrue(holder.exists, "\(name): the typed text arrived in no field")
        // Above the keys or not, from the page's own visual viewport: WebKit's AX frames do not
        // follow the page when the keyboard scrolls it (the second live run read a field shown
        // above the keys as under them).
        let viewport = viewportVerdict(app)
        XCTAssertTrue(viewport.hasPrefix("visible"),
                      "\(name): the focused field is not inside what the keyboard leaves showing (\(viewport))")
        if holder.exists {
            if let column {
                XCTAssertTrue(holder.frame.maxX > column.minX && holder.frame.minX < column.maxX,
                              "\(name): the text went into another column's field (\(holder.frame) vs column \(column))")
            }
        }
        XCTAssertEqual(location(app), before, "\(name): the page navigated while typing")
        try stillShowing()
    }

    // MARK: - Reading the screen

    private func openTask() throws -> UITestFixtures.TaskRef {
        guard let task = fixtures.tasks.classic.first(where: { $0.completed != true }) else {
            throw UITestFailure("The run seeded no open task")
        }
        return task
    }

    @MainActor
    private func location(_ app: XCUIApplication) -> String {
        app.staticTexts[Self.urlIdentifier].firstMatch.label
    }

    /// `WebKeyboardCheck.viewportVerdict` for the focused field, once the page has reported it
    /// (it reports every 250 ms while something has focus).
    @MainActor
    private func viewportVerdict(_ app: XCUIApplication) -> String {
        let line = app.staticTexts[Self.viewportIdentifier].firstMatch
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !line.exists || line.label == "no field focused" {
            Thread.sleep(forTimeInterval: 0.25)
        }
        return line.exists ? line.label : "no viewport line"
    }

    /// The task's details, open: through `?task=`, and if that shows no comment composer (the
    /// iPhone highlighted the row instead), by tapping the row as a finger would.
    @MainActor
    private func openDetails(_ task: UITestFixtures.TaskRef) throws -> XCUIApplication {
        let app = try open("/lists/\(fixtures.lists.main.id)?task=\(task.id)", waitingFor: task.title)
        if !commentComposer(app).waitForExistence(timeout: 4) {
            let row = app.webViews.staticTexts[task.title].firstMatch
            attach(app, "details - before tapping the row")
            UITestLaunch.tapCenter(row)
            guard commentComposer(app).waitForExistence(timeout: 10) else {
                attach(app, "details - did not open")
                throw UITestFailure("Tapping \"\(task.title)\" opened no task details (no comment composer)")
            }
        }
        return app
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

    /// Inside the window and not under the keyboard.
    @MainActor
    private func onScreen(_ app: XCUIApplication, _ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        let window = app.windows.firstMatch.frame
        guard frame.width > 0, frame.height > 0,
              window.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, frame.midY > keyboard.frame.minY { return false }
        return true
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
