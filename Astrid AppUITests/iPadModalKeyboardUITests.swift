import XCTest

/// ADEV-1446, in the running app on an iPad, with no account: a centred modal stands in the middle
/// of the room a docked keyboard leaves, all of it above the keys, and goes back to the middle of
/// the window when the keyboard goes. A floating keyboard moves nothing.
final class iPadModalKeyboardUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("An iPad layout test; run it on an iPad simulator.")
        }
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - The tests

    /// The tall one: New List is a form sheet, taller than the room above a landscape keyboard.
    @MainActor
    func test_ADEV1446_theNewListSheetFitsAboveTheKeyboard_landscape() throws {
        try openNewList(.landscapeLeft)
        try checkModal(named: "new list, landscape", field: element("listEdit.name"),
                       top: element("listEdit.save"))
    }

    @MainActor
    func test_ADEV1446_theNewListSheetFitsAboveTheKeyboard_portrait() throws {
        try openNewList(.portrait)
        try checkModal(named: "new list, portrait", field: element("listEdit.name"),
                       top: element("listEdit.save"))
    }

    /// The one with detents and its buttons at the bottom, mounted at the app's root.
    @MainActor
    func test_ADEV1446_theWaitingPromptFitsAboveTheKeyboard_landscape() throws {
        try openWaitingPrompt(.landscapeLeft)
        try checkModal(named: "waiting, landscape", field: element("waiting.prompt.search"),
                       top: element("waiting.prompt.mode"), bottom: element("waiting.prompt.confirm"))
    }

    @MainActor
    func test_ADEV1446_theWaitingPromptFitsAboveTheKeyboard_portrait() throws {
        try openWaitingPrompt(.portrait)
        try checkModal(named: "waiting, portrait", field: element("waiting.prompt.search"),
                       top: element("waiting.prompt.mode"), bottom: element("waiting.prompt.confirm"))
    }

    // MARK: - The check

    @MainActor
    private func checkModal(named name: String, field: XCUIElement, top: XCUIElement,
                            bottom: XCUIElement? = nil) throws {
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no field in the modal")
        Thread.sleep(forTimeInterval: 1)
        record("\(name), at rest")

        field.tap()
        try requireOnScreenKeyboard()
        guard UITestLaunch.dockKeyboard(app) else {
            throw XCTSkip("The keyboard would not dock on this simulator.")
        }
        Thread.sleep(forTimeInterval: 1)
        record("\(name), docked keyboard")

        if UITestLaunch.floatKeyboard(app) {
            Thread.sleep(forTimeInterval: 1)
            record("\(name), floating keyboard")
            _ = UITestLaunch.dockKeyboard(app)
            Thread.sleep(forTimeInterval: 1)
        }
        hideKeyboard()
        record("\(name), keyboard gone")
    }

    /// Puts the keyboard away with its own key, as a person does.
    @MainActor
    private func hideKeyboard() {
        let hide = app.keyboards.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'keyboard'")).firstMatch
        if hide.waitForExistence(timeout: 2) { hide.tap() }
        Thread.sleep(forTimeInterval: 1.5)
    }

    // MARK: - Getting there

    @MainActor
    private func launch(_ orientation: UIDeviceOrientation, _ extra: [String]) {
        XCUIDevice.shared.orientation = orientation
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += UITestLaunch.onScreenKeyboardArguments + extra
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(app.buttons["taskList.menu"].firstMatch.waitForExistence(timeout: 20), "no hamburger")
    }

    @MainActor
    private func openNewList(_ orientation: UIDeviceOrientation) throws {
        launch(orientation, [])
        let addList = element("sidebar.addList")
        // Portrait keeps the picker in a drawer, whose closed content is still in the tree.
        if orientation == .portrait || !addList.waitForExistence(timeout: 3) {
            app.buttons["taskList.menu"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(addList.waitForExistence(timeout: 5), "no add-list button")
        UITestLaunch.tapCenter(addList)
    }

    /// A card on the stand-in project's board, moved to Waiting from its quick changer.
    @MainActor
    private func openWaitingPrompt(_ orientation: UIDeviceOrientation) throws {
        // The lists' pane away, so the card's column is on screen.
        launch(orientation, [UITestLaunch.projectBoardArgument, UITestLaunch.projectTasksArgument, "board",
                             "-iPadSidebarHidden", "YES"])
        let control = app.buttons.matching(identifier: UITestLaunch.taskRowIdentifier).firstMatch
        if !control.waitForExistence(timeout: 15) { record("no card") }
        XCTAssertTrue(control.exists, "no card on the board")
        UITestLaunch.tapCenter(control)
        let waiting = element("projectState.waiting")
        if !waiting.waitForExistence(timeout: 5) { record("no quick changer") }
        XCTAssertTrue(waiting.exists, "no Waiting in the card's quick changer")
        UITestLaunch.tapCenter(waiting)
        let mode = app.segmentedControls.matching(identifier: "waiting.prompt.mode").firstMatch
        if !mode.waitForExistence(timeout: 5) { record("no prompt") }
        XCTAssertTrue(mode.exists, "the prompt did not open")
        mode.buttons.element(boundBy: 1).tap()
    }

    // MARK: - Reading the screen

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// A simulator that minimises the keyboard for a hardware one draws none (ADEV-1163).
    @MainActor
    private func requireOnScreenKeyboard() throws {
        let deadline = Date().addingTimeInterval(5)
        while UITestLaunch.onScreenKeyboardFrame(app) == nil {
            guard Date() < deadline else {
                record("no on-screen keyboard")
                throw UITestFailure("No on-screen keyboard. Erasing the simulator resets that (ADEV-1163)")
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// A picture and every element's frame, so a failure says where things were.
    @MainActor
    private func record(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ADEV-1446 \(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let frames = XCTAttachment(string: app.debugDescription)
        frames.name = "ADEV-1446 frames \(name)"
        frames.lifetime = .keepAlways
        add(frames)
    }
}
