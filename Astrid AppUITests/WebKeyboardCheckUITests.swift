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
    /// Must match `WebKeyboardCheck.watchIdentifier`.
    static let watchIdentifier = "keyboardCheck.watch"
    /// Must match `WebKeyboardCheck.watchArgument`.
    static let watchArgument = "-keyboardCheckWatch"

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
        // By its placeholder: an iPad's first text view is the messages panel's, and this passed by
        // typing there while the add bar was under the keys (ADEV-1672).
        let field = UITestLaunch.webQuickAddField(app)
        guard field.waitForExistence(timeout: 10) else {
            attach(app, "the list's quick add not found")
            throw UITestFailure("Could not find the list's quick add")
        }
        try check(app, named: "list quick add", tap: { UITestLaunch.tapCenter(field) }) {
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
        // The page watches the Doing card: WebKit's AX frames do not follow the board's snap
        // scroller (the third live run read the Doing column on screen as x=464 on a 402 pt phone).
        let app = try open("/lists/\(board.id)", waitingFor: inbox.title, watch: doing.title)
        try showView(app, until: "Show list")  // the rotator offers the list once the board shows
        // A phone shows one column at a time and opens on Inbox: page to Doing as a finger would,
        // from the empty space under the cards so the drag never picks a card up.
        for page in 0..<5 where !watched(app).visible {
            let window = app.windows.firstMatch.frame
            // An iPad shows the messages panel beside the board, on the right: start inside the board.
            let wide = window.width > 600
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: window.width * (wide ? 0.45 : 0.85), dy: window.height * 0.55))
            let end = start.withOffset(CGVector(dx: -window.width * (wide ? 0.4 : 0.7), dy: 0))
            start.press(forDuration: 0.05, thenDragTo: end)
            Thread.sleep(forTimeInterval: 0.8)
            attach(app, "board - page \(page + 1)")
        }
        let card = watched(app)
        guard card.visible, let cardFrame = card.frame else {
            attach(app, "board - Doing column not reached")
            throw UITestFailure("Could not page the board to the Doing column (\(card.line))")
        }
        // The Doing add bar: across from the card, at the add bars' height (AX heights hold; only
        // the horizontal frames go stale).
        let bars = app.webViews.textViews.matching(NSPredicate(format: "placeholderValue == %@", "Add task"))
            .allElementsBoundByIndex.filter { $0.frame.minY >= cardFrame.maxY }
        guard let barY = bars.map({ $0.frame.midY }).min() else {
            attach(app, "board - no add bar in Doing")
            throw UITestFailure("No add bar under the Doing column")
        }
        try check(app, named: "board Doing add bar", tap: {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: cardFrame.midX, dy: barY)).tap()
        }) {
            let after = self.watched(app)
            // Sideways only: the keyboard lifts the board to its add bar, which can put the card off
            // the top (y -178 on an iPhone 17, ADEV-1122). Another column is a sideways move.
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(after.frame.map { $0.midX > window.minX && $0.midX < window.maxX } ?? false,
                          "The Doing column left the screen after tapping its add bar: focus moved to another column (\(after.line))")
            XCTAssertTrue(after.line.hasSuffix("field in its column"),
                          "The focused field is not in the Doing column (\(after.line))")
            // Not asserted: where the column sits. An iPad scrolls a half-clipped Doing column fully
            // into view when its add bar takes focus (the fourth live run: 440 -> 190 pt), which is
            // the browser revealing the focused field, not focus moving to another column.
        }
    }

    @MainActor
    func testADEV984_commentComposer() throws {
        let app = try openDetails(try openTask())
        let field = try input(app, where: "placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@",
                              "comment", "comment", named: "the comment composer")
        try check(app, named: "comment composer", tap: { UITestLaunch.tapCenter(field) }) {
            XCTAssertTrue(self.commentComposer(app).exists, "The task closed after typing a comment")
        }
    }

    @MainActor
    func testADEV984_messageComposer() throws {
        let app = try open("/lists/\(fixtures.lists.main.id)", waitingFor: try openTask().title)
        let composer = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "placeholderValue CONTAINS[c] %@", "Message")).firstMatch
        // An iPad shows the messages beside the list; a phone shows one view at a time.
        if !composer.waitForExistence(timeout: 3) {
            try showView(app, until: "Show list", from: ["Show messages"])
        }
        let field = try input(app, where: "placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@",
                              "Message", "Message", named: "the message composer")
        try check(app, named: "message composer", tap: { UITestLaunch.tapCenter(field) }) {
            XCTAssertTrue(composer.exists, "The messages panel closed after typing a message")
        }
    }

    @MainActor
    func testADEV984_taskTitleInDetails() throws {
        let task = try openTask()
        // The page finds the title's last copy on screen (the details come after the row) and says
        // where it really is: its AX frame sent the second run's tap into the list chip below it.
        let app = try openDetails(task, watch: task.title)
        let title = watched(app)
        guard title.visible, let frame = title.frame else {
            attach(app, "task title - not on screen")
            throw UITestFailure("The task details show no title (\(title.line))")
        }
        try check(app, named: "task title", tap: {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }) {
            XCTAssertTrue(self.commentComposer(app).exists, "The task closed after editing its title")
        }
    }

    // MARK: - Steps

    @MainActor
    private func open(_ path: String, waitingFor text: String, watch: String? = nil) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launchArguments += [Self.urlArgument, path]
        if let watch { app.launchArguments += [Self.watchArgument, watch] }
        app.launch()
        guard app.webViews.firstMatch.waitForExistence(timeout: 20) else {
            attach(app, "no web view")
            throw UITestFailure("The keyboard check's web view did not appear — is this a Debug build?")
        }
        // Of any type: a board card is neither a text nor a button to WebKit (ADEV-1235, ADEV-1672).
        guard UITestLaunch.webElements(app, NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            .waitForExistence(timeout: 30) else {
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

    /// Tap, wait for the keyboard, type, then check what Jon's bugs broke.
    @MainActor
    private func check(_ app: XCUIApplication, named name: String, tap: () -> Void,
                       stillShowing: () throws -> Void) throws {
        let before = location(app)
        attach(app, "\(name) - before")
        tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 10) else {
            attach(app, "\(name) - no keyboard")
            throw UITestFailure("No software keyboard after tapping \(name) — a remembered hardware keyboard? (ADEV-214)")
        }
        // An iPad's floating keyboard covers no edge of the page, so every field passes (ADEV-1122).
        guard UITestLaunch.dockKeyboard(app) else {
            attach(app, "\(name) - keyboard not docked")
            throw UITestFailure("\(name): the keyboard would not dock, so nothing would be checked against it")
        }
        Thread.sleep(forTimeInterval: 1.0)  // WebKit scrolls the field into view after the keyboard lands
        attach(app, "\(name) - keyboard up")

        // On the on-screen keys, as a finger types. `typeText` counts as a hardware keyboard: iOS
        // put the on-screen one away, and the check passed with nothing covering the page (ADEV-1122).
        XCTAssertTrue(UITestLaunch.tapKeys(typed, in: app), "\(name): a key was missing from the on-screen keyboard")
        Thread.sleep(forTimeInterval: 0.5)
        attach(app, "\(name) - typed")
        XCTAssertTrue(keyboard.exists && keyboard.frame.minY < app.windows.firstMatch.frame.maxY - 100,
                      "\(name): the on-screen keyboard went away while typing, so nothing was checked against it")

        // From the page itself: whether the focused field is inside the visual viewport (WebKit's
        // AX frames do not follow the page when the keyboard scrolls it; the second live run read
        // a field shown above the keys as under them) and what it holds (the iPad run's AX tree
        // showed the typed text in no field).
        let viewport = viewportVerdict(app, containing: typed)
        XCTAssertTrue(viewport.contains("text \"") && viewport.contains(typed),
                      "\(name): the typed text did not arrive in the focused field (\(viewport))")
        XCTAssertTrue(viewport.hasPrefix("visible"),
                      "\(name): the focused field is not inside what the keyboard leaves showing (\(viewport))")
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
    private func viewportVerdict(_ app: XCUIApplication, containing text: String) -> String {
        let line = app.staticTexts[Self.viewportIdentifier].firstMatch
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !line.exists || !line.label.contains(text) {
            Thread.sleep(forTimeInterval: 0.25)
        }
        return line.exists ? line.label : "no viewport line"
    }

    /// Where the page says the watched text is (`WebKeyboardCheck.watchVerdict`), in window
    /// points: the page's visual-viewport CSS pixels from the web view's top left, at zoom 1.
    @MainActor
    private func watched(_ app: XCUIApplication) -> (visible: Bool, frame: CGRect?, line: String) {
        let element = app.staticTexts[Self.watchIdentifier].firstMatch
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !element.exists || element.label == "watch not found" {
            Thread.sleep(forTimeInterval: 0.25)
        }
        Thread.sleep(forTimeInterval: 0.3)  // one more report, so a settling scroll is counted
        let line = element.exists ? element.label : "no watch line"
        let numbers = line.replacingOccurrences(of: "–", with: " ")
            .replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").compactMap { Double($0) }
        guard numbers.count >= 4 else { return (false, nil, line) }
        let web = app.webViews.firstMatch.frame
        let frame = CGRect(x: web.minX + numbers[0], y: web.minY + numbers[2],
                           width: numbers[1] - numbers[0], height: numbers[3] - numbers[2])
        return (line.hasPrefix("watch visible"), frame, line)
    }

    /// The task's details, open: through `?task=`, and if that shows no comment composer (the
    /// iPhone highlighted the row instead), by tapping the row as a finger would.
    @MainActor
    private func openDetails(_ task: UITestFixtures.TaskRef, watch: String? = nil) throws -> XCUIApplication {
        let app = try open("/lists/\(fixtures.lists.main.id)?task=\(task.id)", waitingFor: task.title, watch: watch)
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
