import XCTest

/// ADEV-963 and ADEV-967, in the running app on an iPad, with no account (no session to mint),
/// except the list-messages test, which needs one and skips without it.
///
/// ADEV-963: in portrait the keyboard made the shell wider than tall, the shell swapped to the
/// landscape layout mid-typing, and the field it had just focused was torn down: the keyboard
/// dropped and came back late. ADEV-967: a left-to-right swipe on a list's rows did not reveal the
/// list picker on an iPad, though it does on a phone.
final class iPadKeyboardAndSwipeUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("An iPad layout test; run it on an iPad simulator.")
        }
    }

    /// Portrait, no account: the welcome screen's "Use without account".
    @MainActor
    private func launchLocal(_ orientation: UIDeviceOrientation = .portrait, extraArguments: [String] = []) {
        XCUIDevice.shared.orientation = orientation
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += extraArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
    }

    override func tearDownWithError() throws {
        app = nil
    }

    @MainActor
    private var field: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "quickAdd.field").firstMatch
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A simulator already on its hardware keyboard parks the software one below the window, where
    /// its keys cannot be tapped (ADEV-1145: seen on a new iPad Air 11" simulator, iOS 27.2). There
    /// is no software keyboard to minimise then, so `typeText` is safe.
    @MainActor
    private var keyboardIsOffScreen: Bool {
        let key = app.keyboards.keys.firstMatch
        return key.exists && key.frame.minY >= app.windows.firstMatch.frame.maxY
    }

    /// Types by tapping the on-screen keys. `typeText` switches the simulator to its hardware
    /// keyboard, and on iOS 27.2 UIKit crashes minimising the software keyboard for it
    /// (`hardwareKeyboardAvailabilityChanged`, then an unrecognised selector in the input views).
    @MainActor
    private func tapKeys(_ text: String) {
        if keyboardIsOffScreen { return app.typeText(text) }
        for character in text {
            // The iPad keyboard labels its letter keys in capitals.
            let key = app.keyboards.keys.matching(NSPredicate(format: "label ==[c] %@", String(character))).firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 3), "no '\(character)' key")
            key.tap()
        }
    }

    @MainActor
    private func tapReturn() {
        if keyboardIsOffScreen { return app.typeText("\n") }
        let key = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'return'")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 3), "no return key")
        key.tap()
    }

    /// Waits for the software keyboard. The 13" iPad simulator does not expose its keyboard to
    /// XCUITest at all (measured 2026-12-19, iOS 27.2: the field rises, no Keyboard element), so a
    /// test that types skips there rather than failing on the simulator.
    @MainActor
    private func waitForKeyboard() throws {
        guard app.keyboards.firstMatch.waitForExistence(timeout: 5) else {
            throw XCTSkip("This simulator does not expose its keyboard to XCUITest; use the 11-inch iPad.")
        }
    }

    /// For a test about where the keyboard is, a drawn one. A simulator that minimises it for a
    /// hardware keyboard has a Keyboard element and draws nothing (ADEV-1163): a failure that says
    /// how to put it right, not a skip, because the test would otherwise guard nothing unnoticed.
    @MainActor
    private func requireOnScreenKeyboard() throws {
        let deadline = Date().addingTimeInterval(5)
        while UITestLaunch.onScreenKeyboardFrame(app) == nil {
            guard Date() < deadline else {
                attach("no on-screen keyboard")
                throw UITestFailure(
                    "No on-screen keyboard (its frame is \(app.keyboards.firstMatch.frame)): the simulator minimises "
                    + "it for a hardware keyboard. Erasing the simulator resets that (ADEV-1163)")
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    @MainActor
    private var listTitle: XCUIElement {
        app.descendants(matching: .any).matching(identifier: UITestLaunch.taskListTitleIdentifier).firstMatch
    }

    @MainActor
    func test_ADEV963_theKeyboardStaysUpAndTheLayoutHoldsInPortrait() throws {
        launchLocal()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no quick-add field")
        let titleBefore = listTitle.frame.minX
        field.tap()
        try waitForKeyboard()
        // Give a layout swap time to happen: it rebuilt the panes and dropped the field.
        Thread.sleep(forTimeInterval: 2)
        attach("ADEV-963 keyboard up")
        // Portrait's list starts at the window's edge; the landscape layout puts the picker there.
        XCTAssertEqual(listTitle.frame.minX, titleBefore, accuracy: 20,
                       "the shell changed layout when the keyboard came up")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard went away by itself")
        tapKeys("ok")
        // Auto-capitalisation makes it "Ok".
        XCTAssertTrue(String(describing: field.value ?? "").lowercased().contains("ok"),
                      "typing did not land in the field")
    }

    /// ADEV-963, Jon's screenshot of build 1750: with the floating keyboard up, every pane still
    /// ended a docked keyboard's height above the bottom, the add-task bars with them. A floating
    /// keyboard takes no room, so the bar must stay where it rests.
    @MainActor
    func test_ADEV963_theFloatingKeyboardLeavesTheAddBarWhereItRests() throws {
        launchLocal(.landscapeLeft, extraArguments: UITestLaunch.onScreenKeyboardArguments)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no quick-add field")
        // The add button, not the field: the focused field grows toward the keyboard's top, and
        // with no docked keyboard its frame runs to the window's edge while the bar stays put.
        let addButton = app.buttons["quickAdd.add"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5), "no add button")
        let restingMaxY = addButton.frame.maxY
        field.tap()
        try waitForKeyboard()
        try requireOnScreenKeyboard()
        // Docked first, the path Jon hit: the simulator remembers a floating keyboard, so spread
        // it back out when it comes up floating. The app keeps the docked room itself on iPad now,
        // so the bar must clear it.
        if UITestLaunch.dockKeyboard(app) {
            attach("ADEV-963 docked keyboard")
            XCTAssertLessThanOrEqual(addButton.frame.maxY, app.keyboards.firstMatch.frame.minY + 2,
                                     "the docked keyboard covers the add-task field")
        }
        guard UITestLaunch.floatKeyboard(app) else {
            attach("ADEV-963 keyboard did not float")
            throw XCTSkip("The keyboard did not float on this simulator.")
        }
        Thread.sleep(forTimeInterval: 1)  // the bar's own animation
        attach("ADEV-963 floating keyboard")
        XCTAssertEqual(addButton.frame.maxY, restingMaxY, accuracy: 8,
                       "the add-task bar moved up for a floating keyboard")
    }

    /// ADEV-1441: search is the header's own field at the top of the screen, so the keyboard leaves
    /// it where the header rests. It was pushed up and out of the header's place.
    @MainActor
    func test_ADEV1441_theKeyboardLeavesTheSearchFieldAtTheTop_landscape() throws {
        try checkSearchFieldStaysPut(.landscapeLeft)
    }

    @MainActor
    func test_ADEV1441_theKeyboardLeavesTheSearchFieldAtTheTop_portrait() throws {
        try checkSearchFieldStaysPut(.portrait)
    }

    /// Every element's frame, so a failure says what moved.
    @MainActor
    private func note(_ name: String) {
        let text = XCTAttachment(string: app.debugDescription)
        text.name = name
        text.lifetime = .keepAlways
        add(text)
    }

    @MainActor
    private func checkSearchFieldStaysPut(_ orientation: UIDeviceOrientation) throws {
        launchLocal(orientation, extraArguments: UITestLaunch.onScreenKeyboardArguments)
        let restingMidY = listTitle.frame.midY
        let headerSearch = app.descendants(matching: .any).matching(identifier: "sidebar.headerSearch").firstMatch
        // Portrait keeps the picker in a drawer, whose closed content still reads as hittable.
        if orientation == .portrait || !headerSearch.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(headerSearch.waitForExistence(timeout: 5), "no search button")
        Thread.sleep(forTimeInterval: 1)
        note("ADEV-1441 frames at rest")
        let sidebarMidY = headerSearch.frame.midY
        UITestLaunch.tapCenter(headerSearch)
        let search = app.descendants(matching: .any).matching(identifier: "search.field").firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "no search field")
        try waitForKeyboard()
        try requireOnScreenKeyboard()
        let keyboard = try dockKeyboard()
        Thread.sleep(forTimeInterval: 2)
        attach("ADEV-1441 keyboard up")
        note("ADEV-1441 frames keyboard up")
        XCTAssertTrue(keyboard.exists)
        XCTAssertEqual(search.frame.midY, restingMidY, accuracy: 6, "the keyboard moved the search field")
        let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Search tasks'")).firstMatch
        XCTAssertTrue(hint.exists, "no hint under the search field")
        XCTAssertLessThanOrEqual(hint.frame.maxY, keyboard.frame.minY, "the search hint is behind the keyboard")
        if orientation != .portrait {
            XCTAssertEqual(headerSearch.frame.midY, sidebarMidY, accuracy: 6, "the keyboard moved the sidebar")
        }
        tapKeys("ab")
        Thread.sleep(forTimeInterval: 1)
        attach("ADEV-1441 typed")
        XCTAssertEqual(search.frame.midY, restingMidY, accuracy: 6, "typing moved the search field")
    }

    /// ADEV-963, Jon on builds 1756/1757: "keyboard doesn't raise for list messages". The iPad's
    /// messages pane sits beside the list's navigation stack, not in one, so when the app took the
    /// keyboard's room over from SwiftUI the pane was left with none: its input stayed under the
    /// docked keyboard. Needs an account (the pane's input is only there signed in).
    @MainActor
    func test_ADEV963_theListMessagesInputClearsTheDockedKeyboard() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app = UITestLaunch.makeApp()
        app.launchArguments += UITestLaunch.onScreenKeyboardArguments
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        let input = app.descendants(matching: .any).matching(identifier: UITestLaunch.commentFieldIdentifier).firstMatch
        // The pane's hide is remembered on the device: start from showing, whatever a run left.
        if !input.waitForExistence(timeout: 10) {
            let toggle = app.buttons["messages.togglePane"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no messages pane beside the list")
            toggle.tap()
        }
        XCTAssertTrue(input.waitForExistence(timeout: 15), "no list-messages input")
        // The attach button, not the field: a focused field's frame can run to the window's edge.
        let attachButton = app.buttons["comment.attachMenu"]
        XCTAssertTrue(attachButton.waitForExistence(timeout: 5), "no attach button on the messages input")
        input.tap()
        try waitForKeyboard()
        try requireOnScreenKeyboard()
        let keyboard = try dockKeyboard()
        attach("ADEV-963 list messages, docked keyboard")
        XCTAssertLessThanOrEqual(attachButton.frame.maxY, keyboard.frame.minY + 2,
                                 "the docked keyboard covers the list-messages input")
    }

    /// ADEV-1271: the messages pane stays beside the list when another list is opened, and it loaded
    /// only once, so it kept the first list's messages. It shows the open list's, both ways.
    @MainActor
    func test_ADEV1271_theMessagesPaneFollowsTheOpenList() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app = UITestLaunch.makeApp()
        app.launchArguments += UITestLaunch.onScreenKeyboardArguments
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        let lists = try XCTUnwrap(UITestLaunch.fixtures, "the run has no fixtures").lists
        let board = try XCTUnwrap(lists.board, "the run seeds a board")

        // Both panes' hides are remembered on the device: start from showing, whatever a run left.
        if !addList.waitForExistence(timeout: 5) { menu.tap() }
        let toggle = app.buttons["messages.togglePane"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no messages button")
        if toggle.label == "Show messages" { toggle.tap() }

        try openInPicker(lists.main.id)
        let input = app.descendants(matching: .any).matching(identifier: UITestLaunch.commentFieldIdentifier).firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15), "no list-messages input")
        input.tap()
        try waitForKeyboard()
        tapKeys("zebra")
        app.buttons["comment.send"].firstMatch.tap()
        // The bubble, not the draft: the input is a text view, so it is not a static text.
        let sent = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'zebra'")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 15), "the message did not appear in its own list")
        attach("ADEV-1271 the first list's messages")

        try openInPicker(board.id)
        let empty = app.descendants(matching: .any).matching(identifier: "emptyState.chatEmpty").firstMatch
        let followed = empty.waitForExistence(timeout: 15)
        attach("ADEV-1271 the second list's messages")
        XCTAssertTrue(followed, "the messages pane did not load the second list's (empty) messages")
        XCTAssertFalse(sent.exists, "the first list's message is still showing beside the second list")

        try openInPicker(lists.main.id)
        XCTAssertTrue(sent.waitForExistence(timeout: 15), "going back did not bring the first list's messages back")
    }

    /// Opens a list from the picker's pane, which stays on screen in landscape.
    @MainActor
    private func openInPicker(_ listId: String) throws {
        let row = app.descendants(matching: .any).matching(identifier: "sidebar.list.\(listId)").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no row for the list in the picker")
        // Over the keyboard the user card covers a row this far down, and took the tap (ADEV-1577).
        let hide = app.keyboards.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hide keyboard'")).firstMatch
        if hide.exists {
            hide.tap()
            UITestLaunch.waitForDisappearance(app.keyboards.firstMatch)
            Thread.sleep(forTimeInterval: 1)
        }
        UITestLaunch.tapCenter(row)
    }

    /// Spreads a floating keyboard back out: the simulator remembers a floating one.
    @MainActor
    private func dockKeyboard() throws -> XCUIElement {
        guard UITestLaunch.dockKeyboard(app) else {
            throw XCTSkip("The keyboard would not dock on this simulator.")
        }
        return app.keyboards.firstMatch
    }

    @MainActor
    func test_ADEV967_aSwipeAcrossTheRowsRevealsThePicker() throws {
        launchLocal()
        try addThreeTasks()
        guard let row = UITestLaunch.waitForFirstVisibleRow(app) else {
            attach("ADEV-967 no rows")
            throw UITestFailure("the tasks were not added")
        }
        let drawerDismiss = app.descendants(matching: .any).matching(identifier: "sidebar.drawerDismiss").firstMatch
        XCTAssertFalse(drawerDismiss.exists, "the drawer was open before the swipe")

        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 300, dy: 0)))

        let opened = drawerDismiss.waitForExistence(timeout: 3)
        attach("ADEV-967 after the swipe")
        XCTAssertTrue(opened, "a left-to-right swipe on a row did not reveal the list picker")
    }

    /// 3-column landscape with the picker's pane hidden (ADEV-879): the swipe had nothing to call
    /// there, so the lists were gone until the hamburger brought them back.
    @MainActor
    func test_ADEV967_landscapeASwipeBringsBackAHiddenPane() throws {
        launchLocal(.landscapeLeft)
        try addThreeTasks()
        let addList = app.descendants(matching: .any).matching(identifier: "sidebar.addList").firstMatch
        let menu = app.descendants(matching: .any).matching(identifier: "taskList.menu").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "no hamburger")
        // The pane's hide is remembered on the device: start from showing, whatever a run left.
        if !addList.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(addList.waitForExistence(timeout: 5), "the picker pane was not showing in landscape")
        menu.tap()
        XCTAssertTrue(UITestLaunch.waitForDisappearance(addList, timeout: 3), "the hamburger did not hide the pane")
        guard let row = UITestLaunch.waitForFirstVisibleRow(app) else { throw UITestFailure("no rows") }

        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 300, dy: 0)))

        let shown = addList.waitForExistence(timeout: 3)
        attach("ADEV-967 landscape after the swipe")
        XCTAssertTrue(shown, "a left-to-right swipe on a row did not bring back the hidden picker pane")
    }

    /// ADEV-1130 (it replaces ADEV-1000's rail): hidden, the messages pane leaves nothing behind and
    /// its button is the last one in the list's header. Shown, the button sits at the pane's leading
    /// edge, level with the header's own controls.
    @MainActor
    func test_ADEV1130_theMessagesButtonSitsWithTheHeadersControls() throws {
        launchLocal(.landscapeLeft)
        let toggle = app.buttons["messages.togglePane"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no messages button")
        let title = app.descendants(matching: .any).matching(identifier: "taskList.title").firstMatch
        let window = app.windows.firstMatch.frame
        // The hide is remembered on the device. UI tests run in English ("chat.show_messages").
        if toggle.label != "Show messages" { toggle.tap(); Thread.sleep(forTimeInterval: 1) }
        attach("ADEV-1130 messages hidden")
        XCTAssertEqual(toggle.label, "Show messages", "the pane did not hide")
        XCTAssertEqual(app.buttons.matching(identifier: "messages.togglePane").count, 1, "two messages buttons")
        XCTAssertEqual(toggle.frame.midY, title.frame.midY, accuracy: 1.5, "hidden: not level with the header")
        let filter = app.buttons["myTasksFilterButton"]
        XCTAssertTrue(filter.exists, "no filter button in the header")
        XCTAssertGreaterThan(toggle.frame.minX, filter.frame.maxX, "the button is not right of the filter")
        XCTAssertLessThan(window.maxX - field.frame.maxX, 100, "an empty strip is left beside the list")

        toggle.tap()
        Thread.sleep(forTimeInterval: 1)
        attach("ADEV-1130 messages shown")
        XCTAssertEqual(toggle.label, "Hide messages", "the pane did not show")
        XCTAssertEqual(app.buttons.matching(identifier: "messages.togglePane").count, 1, "two messages buttons")
        XCTAssertEqual(toggle.frame.midY, title.frame.midY, accuracy: 1.5, "shown: not level with the header")
        XCTAssertGreaterThan(toggle.frame.minX, filter.frame.maxX, "the button is not in the messages pane")
    }

    /// ADEV-1108: in portrait the gear opened Settings behind the drawer and left the drawer over
    /// it. A tap in the sidebar opens its page and closes the drawer, as a list's row does.
    @MainActor
    func test_ADEV1108_theGearClosesTheDrawer() throws {
        launchLocal()
        try tapInDrawer("sidebar.settings", name: "gear")
        XCTAssertTrue(app.staticTexts["Settings"].firstMatch.waitForExistence(timeout: 5), "Settings did not open")
    }

    /// ADEV-1108, the same path from the user card. Needs an account: without one it offers sign-in.
    @MainActor
    func test_ADEV1108_theUserCardClosesTheDrawer() throws {
        XCUIDevice.shared.orientation = .portrait
        app = UITestLaunch.makeApp()
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        try tapInDrawer("sidebar.userCard", name: "user card")
    }

    /// Opens the portrait drawer with the menu, taps `identifier` in it and expects it to close.
    @MainActor
    private func tapInDrawer(_ identifier: String, name: String) throws {
        let drawerDismiss = app.descendants(matching: .any).matching(identifier: "sidebar.drawerDismiss").firstMatch
        let menu = app.buttons["taskList.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "no hamburger")
        menu.tap()
        XCTAssertTrue(drawerDismiss.waitForExistence(timeout: 3), "the hamburger did not open the drawer")
        let button = app.buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(name) in the drawer")
        UITestLaunch.tapCenter(button)
        let closed = UITestLaunch.waitForDisappearance(drawerDismiss, timeout: 4)
        attach("ADEV-1108 after the \(name)")
        XCTAssertTrue(closed, "the \(name) left the drawer open over its page")
    }

    // MARK: - ADEV-1145: the left panel opens and closes with a swipe, in list and board view

    /// The header's hamburger. It rides on the content, so where it sits is where a person sees the
    /// content: at the window's edge with the panel closed, pushed right with it open.
    @MainActor
    private var menu: XCUIElement { app.buttons["taskList.menu"].firstMatch }

    @MainActor
    private var addList: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "sidebar.addList").firstMatch
    }

    @MainActor
    private var drawerDismiss: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "sidebar.drawerDismiss").firstMatch
    }

    /// The board's column titles, left to right.
    @MainActor
    private func columnTitles() -> [XCUIElement] {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'board.column.'"))
            .allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// The app on an empty project's board, no account (`UITestSession.projectBoardArgument`).
    @MainActor
    private func launchBoard(_ orientation: UIDeviceOrientation, extraArguments: [String] = []) {
        XCUIDevice.shared.orientation = orientation
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectBoardArgument] + extraArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "no hamburger")
        let column = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'board.column.'")).firstMatch
        XCTAssertTrue(column.waitForExistence(timeout: 10), "the board never drew its columns")
    }

    /// A sideways swipe at `height` of the window, from x to x (points in the window).
    @MainActor
    private func swipe(from startX: CGFloat, to endX: CGFloat, height: CGFloat = 0.5) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: height))
        origin.withOffset(CGVector(dx: startX, dy: 0))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: endX, dy: 0)))
        Thread.sleep(forTimeInterval: 1)  // the spring, and the board's snap
    }

    @MainActor
    private func assertDrawer(open: Bool, _ message: String, restingAt resting: CGFloat) {
        let half = app.windows.firstMatch.frame.width / 2
        XCTAssertEqual(menu.frame.minX, resting + (open ? half : 0), accuracy: 12, message)
        XCTAssertEqual(drawerDismiss.exists, open, message)
    }

    /// 3-column's pane, showing: its hide is remembered on the device, whatever a run left.
    @MainActor
    private func showPane() {
        if !addList.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(addList.waitForExistence(timeout: 5), "the picker pane was not showing in landscape")
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    func test_ADEV1145_portraitListSwipesOpenAndCloseTheDrawer() throws {
        launchLocal()
        let width = app.windows.firstMatch.frame.width
        let resting = menu.frame.minX
        swipe(from: width * 0.3, to: width * 0.7)
        attach("ADEV-1145 portrait list opened")
        assertDrawer(open: true, "a swipe right on the list did not open the drawer", restingAt: resting)
        swipe(from: width * 0.9, to: width * 0.55)
        attach("ADEV-1145 portrait list closed")
        assertDrawer(open: false, "a swipe left did not close the drawer", restingAt: resting)
    }

    /// ADEV-1593: the same iPad and the same launch opened the board on Waiting most times and on
    /// Inbox the others. One column wide it opens on Inbox, every launch.
    @MainActor
    func test_ADEV1593_aOneColumnBoardOpensOnInboxOnEveryLaunch() throws {
        for launch in 1...4 {
            launchBoard(.portrait)
            Thread.sleep(forTimeInterval: 2)  // the shell's first layouts, and the opening scroll
            attach("ADEV-1593 portrait launch \(launch)")
            assertLeading("Ideas/Inbox", "launch \(launch) did not open on Inbox")
            app.terminate()
        }
    }

    /// ADEV-1593: with several columns side by side the board opens on the leading one.
    @MainActor
    func test_ADEV1593_aWideBoardOpensOnItsLeadingColumn() throws {
        for launch in 1...2 {
            launchBoard(.landscapeLeft, extraArguments: ["-iPadSidebarHidden", "YES"])
            Thread.sleep(forTimeInterval: 2)
            attach("ADEV-1593 landscape launch \(launch)")
            assertLeading("Waiting", "launch \(launch) did not open on the leading column")
            app.terminate()
        }
    }

    /// ADEV-1593: a board turned by hand keeps its place when its width changes. Hiding the messages
    /// is a width change; the opening column must not come back with it.
    @MainActor
    func test_ADEV1593_aBoardTurnedByHandIsNotPulledBackByANewWidth() throws {
        launchBoard(.portrait)
        let toggle = app.buttons["messages.togglePane"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no messages button")
        // The hide is remembered on the device: start from showing, whatever a run left.
        if toggle.label == "Show messages" { toggle.tap(); Thread.sleep(forTimeInterval: 1) }
        assertLeading("Ideas/Inbox", "the board did not open on Inbox")
        let width = app.windows.firstMatch.frame.width
        swipe(from: width * 0.5, to: width * 0.1)
        swipe(from: width * 0.5, to: width * 0.1)
        attach("ADEV-1593 turned twice")
        let turnedTo = leadingColumn()
        XCTAssertFalse(["Waiting", "Ideas/Inbox", nil].contains(turnedTo), "the swipes did not turn the board")

        toggle.tap()
        Thread.sleep(forTimeInterval: 2)
        attach("ADEV-1593 turned, messages hidden")
        let wide = leadingColumn()
        toggle.tap()  // and back to one column, which leaves the messages as the other tests expect
        Thread.sleep(forTimeInterval: 2)
        attach("ADEV-1593 turned, messages shown again")
        XCTAssertEqual(wide, turnedTo, "hiding the messages moved the board")
        XCTAssertEqual(leadingColumn(), turnedTo, "showing the messages again moved the board")
    }

    /// The title of the column at the board's leading edge.
    @MainActor
    private func leadingColumn() -> String? {
        columnTitles().first { $0.frame.minX >= 0 }?.label
    }

    /// The column at the board's leading edge, under the hamburger. "In the window" is not enough:
    /// with the messages beside a one-column board, the next column's title is off the board and
    /// still inside the window.
    @MainActor
    private func assertLeading(_ column: String, _ message: String) {
        let title = app.staticTexts[column].firstMatch
        XCTAssertTrue(title.exists, "\(message): no \(column) column")
        XCTAssertEqual(title.frame.minX, menu.frame.minX, accuracy: 100,"\(message): \(column) is not leading")
    }

    /// At the first column a swipe right opens the drawer; past it the swipe turns the board back
    /// one column and leaves the drawer shut.
    @MainActor
    func test_ADEV1145_portraitBoardSwipesOpenAndCloseTheDrawer() throws {
        launchBoard(.portrait)
        let width = app.windows.firstMatch.frame.width
        let resting = menu.frame.minX
        // One column beside the messages: Waiting is the first, Inbox the next.
        let inbox = app.staticTexts["Ideas/Inbox"].firstMatch
        let waiting = app.staticTexts["Waiting"].firstMatch
        attach("ADEV-1145 portrait board")
        // It opens on Inbox (ADEV-1593), so the first swipe right turns to Waiting.
        assertLeading("Ideas/Inbox", "the board did not open on Inbox")
        swipe(from: width * 0.15, to: width * 0.5)
        assertLeading("Waiting", "a swipe right from Inbox did not turn to Waiting")
        let columnX = waiting.frame.minX

        swipe(from: width * 0.5, to: width * 0.1)
        attach("ADEV-1145 portrait board turned")
        XCTAssertEqual(inbox.frame.minX, columnX, accuracy: 12, "a swipe left did not turn the board")
        swipe(from: width * 0.15, to: width * 0.5)
        attach("ADEV-1145 portrait board turned back")
        XCTAssertEqual(waiting.frame.minX, columnX, accuracy: 12, "a swipe right did not turn the board back")
        assertDrawer(open: false, "a swipe that turned the board also opened the drawer", restingAt: resting)

        swipe(from: width * 0.15, to: width * 0.5)
        attach("ADEV-1145 portrait board opened")
        assertDrawer(open: true, "a swipe right at the first column did not open the drawer", restingAt: resting)
        swipe(from: width * 0.9, to: width * 0.55)
        attach("ADEV-1145 portrait board closed")
        assertDrawer(open: false, "a swipe left did not close the drawer", restingAt: resting)
        XCTAssertTrue(waiting.exists, "the swipes left the board")
    }

    @MainActor
    func test_ADEV1145_landscapeListSwipesHideAndShowThePane() throws {
        launchLocal(.landscapeLeft)
        showPane()
        let width = app.windows.firstMatch.frame.width
        let shownX = menu.frame.minX
        // Up and down still scrolls the lists.
        let pane = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.7))
        pane.press(forDuration: 0.05, thenDragTo: pane.withOffset(CGVector(dx: -40, dy: -300)))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(addList.exists, "scrolling the lists hid the pane")

        swipe(from: width * 0.27, to: width * 0.05)
        attach("ADEV-1145 landscape list hidden")
        XCTAssertFalse(addList.exists, "a swipe left on the pane did not hide it")
        XCTAssertLessThan(menu.frame.minX, shownX - 200, "the list did not take the pane's room")

        swipe(from: width * 0.2, to: width * 0.5)
        attach("ADEV-1145 landscape list shown")
        XCTAssertTrue(addList.exists, "a swipe right on the list did not bring the pane back")
        XCTAssertEqual(menu.frame.minX, shownX, accuracy: 12, "the pane did not come back to its place")
    }

    @MainActor
    func test_ADEV1145_landscapeBoardSwipesHideAndShowThePane() throws {
        launchBoard(.landscapeLeft)
        showPane()
        let width = app.windows.firstMatch.frame.width
        let shownX = menu.frame.minX

        swipe(from: width * 0.4, to: width * 0.65)
        attach("ADEV-1145 landscape board, pane already showing")
        XCTAssertTrue(addList.exists, "a swipe right on the board hid the pane that was showing")

        // Starting on the My Tasks row: the swipe hides the pane and must not open the row.
        let row = app.descendants(matching: .any).matching(identifier: "sidebar.myTasks").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "no My Tasks row in the pane")
        let window = app.windows.firstMatch.frame
        swipe(from: width * 0.27, to: width * 0.05, height: row.frame.midY / window.height)
        attach("ADEV-1145 landscape board hidden")
        XCTAssertFalse(addList.exists, "a swipe left on the pane did not hide it")
        XCTAssertLessThan(menu.frame.minX, shownX - 200, "the board did not take the pane's room")
        XCTAssertFalse(columnTitles().isEmpty, "the swipe on the My Tasks row opened My Tasks")

        swipe(from: width * 0.2, to: width * 0.5)
        attach("ADEV-1145 landscape board shown")
        XCTAssertTrue(addList.exists, "a swipe right at the first column did not bring the pane back")
        XCTAssertEqual(menu.frame.minX, shownX, accuracy: 12, "the pane did not come back to its place")
    }

    /// ADEV-1159: a board's full-screen button did what the hamburger does, so it is gone. An iPad
    /// whose board was left in full screen (the state was remembered) opens with its lists in view.
    @MainActor
    func test_ADEV1159_aBoardHasNoFullScreenButtonAndIsNotLeftInFullScreen() throws {
        launchBoard(.landscapeLeft, extraArguments: ["-iPadBoardFullScreen", "YES", "-iPadSidebarHidden", "NO"])
        attach("ADEV-1159 landscape board")
        XCTAssertFalse(app.buttons["board.fullScreen"].exists, "the full-screen button is still in the header")
        XCTAssertTrue(addList.waitForExistence(timeout: 5), "the board opened in full screen, with no lists")
        XCTAssertGreaterThan(menu.frame.minX, addList.frame.minX, "the lists' pane is not beside the board")
    }

    /// ADEV-1267: a project's hide/show button was only as big as its chevron, so a finger that just
    /// missed it opened the project instead, or did nothing. Taps around the chevron hide and show
    /// the lists; the name still opens the project.
    @MainActor
    func test_ADEV1267_aTapBesideAProjectsChevronHidesOrShowsItsLists() throws {
        launchLocal(.landscapeLeft, extraArguments: [UITestLaunch.sidebarProjectArgument])
        showPane()
        let toggle = app.buttons["sidebar.project.toggle.\(UITestLaunch.standInProjectId)"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no project in the sidebar")
        attach("ADEV-1267 project in the sidebar")
        let title = listTitle.label

        // The chevron, then a finger's near misses: left, right, above and below it.
        let center = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for (dx, dy) in [(0, 0), (-16, 0), (12, 0), (0, -12), (0, 12)] {
            let before = toggle.label
            center.withOffset(CGVector(dx: dx, dy: dy)).tap()
            Thread.sleep(forTimeInterval: 0.8)
            attach("ADEV-1267 tapped \(dx), \(dy)")
            XCTAssertNotEqual(toggle.label, before, "a tap \(dx), \(dy) from the chevron did not toggle the lists")
            XCTAssertTrue(listTitle.exists && listTitle.label == title,
                          "a tap \(dx), \(dy) from the chevron opened the project")
        }

        app.buttons["sidebar.project.open.\(UITestLaunch.standInProjectId)"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        attach("ADEV-1267 tapped the name")
        XCTAssertFalse(listTitle.exists && listTitle.label == title, "the project's name no longer opens the project")
    }

    /// Settings has no hamburger in landscape, so a pane swiped away there needs the swipe back.
    @MainActor
    func test_ADEV1145_landscapeSettingsSwipesHideAndShowThePane() throws {
        launchLocal(.landscapeLeft)
        showPane()
        UITestLaunch.tapCenter(app.buttons["sidebar.settings"].firstMatch)
        XCTAssertTrue(app.staticTexts["Settings"].firstMatch.waitForExistence(timeout: 5), "Settings did not open")
        let width = app.windows.firstMatch.frame.width
        swipe(from: width * 0.27, to: width * 0.05)
        XCTAssertFalse(addList.exists, "a swipe left on the pane did not hide it")
        swipe(from: width * 0.3, to: width * 0.6)
        attach("ADEV-1145 landscape settings shown")
        XCTAssertTrue(addList.exists, "a swipe right on Settings did not bring the pane back")
    }

    // MARK: - ADEV-1183: a left-to-right swipe on the messages closes them

    /// Showing the messages (their hide is remembered on the device), swipes right on them and
    /// expects them gone, with their button back in the header.
    @MainActor
    private func swipeMessagesAway(_ name: String) {
        let toggle = app.buttons["messages.togglePane"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no messages button")
        if toggle.label == "Show messages" { toggle.tap(); Thread.sleep(forTimeInterval: 1) }
        XCTAssertEqual(toggle.label, "Hide messages", "the messages pane did not show")
        let width = app.windows.firstMatch.frame.width
        let paneX = toggle.frame.minX

        // Leftward leaves them alone.
        swipe(from: width - 20, to: paneX + 20)
        XCTAssertEqual(toggle.label, "Hide messages", "a swipe left closed the messages")

        swipe(from: paneX + 30, to: width - 10)
        attach("ADEV-1183 \(name) after the swipe")
        XCTAssertEqual(toggle.label, "Show messages", "a swipe right on the messages did not close them")
    }

    @MainActor
    func test_ADEV1183_portraitASwipeOnTheMessagesClosesThem() throws {
        launchLocal()
        let resting = menu.frame.minX
        swipeMessagesAway("portrait list")
        assertDrawer(open: false, "the swipe that closed the messages also opened the lists", restingAt: resting)
    }

    /// With the lists' pane hidden, the swipe used to bring that back instead.
    @MainActor
    func test_ADEV1183_landscapeASwipeOnTheMessagesClosesThem() throws {
        launchLocal(.landscapeLeft, extraArguments: ["-iPadSidebarHidden", "YES"])
        swipeMessagesAway("landscape list")
        XCTAssertFalse(addList.exists, "the swipe that closed the messages also opened the lists")
    }

    @MainActor
    func test_ADEV1183_aSwipeOnTheMessagesBesideABoardClosesThem() throws {
        launchBoard(.portrait)
        let resting = menu.frame.minX
        swipeMessagesAway("portrait board")
        assertDrawer(open: false, "the swipe that closed the messages also opened the lists", restingAt: resting)
    }

    /// The iPhone-style single column a portrait iPad can be set to: the phone's shell and swipes.
    @MainActor
    func test_ADEV1145_singleColumnPortraitSwipesOpenAndCloseTheSidebar() throws {
        XCUIDevice.shared.orientation = .portrait
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += ["-iPadPortraitMode", "iPhone"]
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "no hamburger")
        let width = app.windows.firstMatch.frame.width
        let resting = menu.frame.minX
        swipe(from: width * 0.3, to: width * 0.7)
        attach("ADEV-1145 single column opened")
        XCTAssertGreaterThan(menu.frame.minX, width * 0.8, "a swipe right on the list did not open the sidebar")
        swipe(from: width * 0.95, to: width * 0.5)
        XCTAssertEqual(menu.frame.minX, resting, accuracy: 12, "a swipe left did not close the sidebar")
    }

    @MainActor
    private func addThreeTasks() throws {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no quick-add field")
        field.tap()
        try waitForKeyboard()
        for title in ["one", "two", "six"] {
            tapKeys(title)
            tapReturn()
        }
        // Put the keyboard away with its own key, so the swipe meets the list as Jon does.
        let hide = app.keyboards.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'keyboard'")).firstMatch
        if !keyboardIsOffScreen, hide.waitForExistence(timeout: 2) { hide.tap() }
        UITestLaunch.waitForDisappearance(app.keyboards.firstMatch, timeout: 3)
    }
}
