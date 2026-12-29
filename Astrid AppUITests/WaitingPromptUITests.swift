import XCTest

/// ADEV-1449: "Waiting on…" in the move-to-Waiting prompt finds a task by name or by id, and its
/// results can be seen and picked with the keyboard up. Driven on an iPad with no account: the
/// stand-in project's tasks, one of which has an id (`UITestProjectTasks`).
final class WaitingPromptUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Must match `UITestProjectTasks`.
    private let waitedOnTitle = "Order the paint"
    private let waitedOnIdentifier = "ADEV-42"

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Run it on an iPad simulator, whose sheet and keyboard are the ones reported.")
        }
    }

    override func tearDownWithError() throws {
        app = nil
    }

    @MainActor
    func testADEV1449_landscape_thePromptFindsATaskByNameAndById() throws {
        try checkPrompt(.landscapeLeft)
    }

    @MainActor
    func testADEV1449_portrait_thePromptFindsATaskByNameAndById() throws {
        try checkPrompt(.portrait)
    }

    // MARK: -

    @MainActor
    private func checkPrompt(_ orientation: UIDeviceOrientation) throws {
        let name = orientation == .portrait ? "portrait" : "landscape"
        try openPrompt(orientation)
        let search = app.textFields["waiting.prompt.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "no search field in the prompt")
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard")
        XCTAssertTrue(UITestLaunch.dockKeyboard(app), "no docked keyboard on this simulator")

        XCTAssertTrue(UITestLaunch.tapKeys("paint", in: app), "could not type the name")
        assertResultIsReachable("\(name) by name")

        XCTAssertTrue(clear(search), "could not empty the field")
        XCTAssertTrue(UITestLaunch.tapKeys("adev", in: app), "could not type the id's letters")
        let digits = app.keyboards.keys.matching(NSPredicate(format: "identifier == 'more' OR label == 'numbers'")).firstMatch
        XCTAssertTrue(digits.waitForExistence(timeout: 3), "no key to the digits")
        digits.tap()
        XCTAssertTrue(UITestLaunch.tapKeys("-42", in: app), "could not type the id's number")
        XCTAssertEqual((search.value as? String)?.lowercased(), waitedOnIdentifier.lowercased(), "the keyboard corrected the id")
        assertResultIsReachable("\(name) by id")

        let result = result
        XCTAssertTrue(result.label.contains(waitedOnIdentifier), "the result does not show its id: \(result.label)")
        result.tap()
        let picked = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "Waiting on", waitedOnIdentifier, waitedOnTitle)).firstMatch
        let isPicked = picked.waitForExistence(timeout: 5)
        picture("\(name) picked")
        XCTAssertTrue(isPicked, "the prompt does not say what was picked")
        XCTAssertTrue(app.buttons["waiting.prompt.confirm"].isEnabled, "a picked task can be confirmed")
    }

    /// A result in the prompt, by the task's title.
    @MainActor
    private var result: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", waitedOnTitle)).firstMatch
    }

    @MainActor
    private func assertResultIsReachable(_ name: String) {
        let found = result.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 1)
        picture(name)
        note("\(name) elements")
        XCTAssertTrue(found, "\(name): nothing found")
        guard let keyboard = UITestLaunch.onScreenKeyboardFrame(app) else {
            return XCTFail("\(name): the keyboard went away")
        }
        XCTAssertLessThanOrEqual(result.frame.maxY, keyboard.minY, "\(name): the result is behind the keyboard")
        XCTAssertTrue(result.isHittable, "\(name): the result cannot be tapped, its frame is \(result.frame)")
    }

    @MainActor
    private func clear(_ field: XCUIElement) -> Bool {
        let delete = app.keyboards.keys["delete"].firstMatch
        guard delete.waitForExistence(timeout: 3) else { return false }
        for _ in 0..<((field.value as? String) ?? "").count { delete.tap() }
        return true
    }

    /// Project task 1, moved to Waiting from its card's quick changer, and the prompt that asks why.
    @MainActor
    private func openPrompt(_ orientation: UIDeviceOrientation) throws {
        XCUIDevice.shared.orientation = orientation
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectBoardArgument, UITestLaunch.projectTasksArgument, "board"]
            + UITestLaunch.onScreenKeyboardArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        let title = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                         UITestLaunch.taskRowIdentifier, "Project task 1")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the project never drew its tasks")
        Thread.sleep(forTimeInterval: 2)
        // The board can rest on Waiting, with the card's column under the messages beside it.
        let messages = app.buttons["messages.togglePane"], menu = app.buttons["taskList.menu"].firstMatch
        XCTAssertTrue(messages.waitForExistence(timeout: 5) && menu.exists, "no board header")
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.6))
        for _ in 0..<3 where title.frame.midX > messages.frame.minX {
            origin.withOffset(CGVector(dx: messages.frame.minX - 40, dy: 0))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: menu.frame.minX + 40, dy: 0)))
            Thread.sleep(forTimeInterval: 1.5)
        }
        picture("board")
        let control = app.buttons.matching(identifier: UITestLaunch.taskRowIdentifier).allElementsBoundByIndex
            .first { abs($0.frame.midY - title.frame.midY) < 30 && $0.frame.maxX <= title.frame.minX }
        UITestLaunch.tapCenter(try XCTUnwrap(control, "the card has no leading control beside its title"))
        let waiting = app.buttons["projectState.waiting"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 5), "the quick changer has no Waiting")
        waiting.tap()
        let mode = app.segmentedControls["waiting.prompt.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 10), "the prompt did not open")
        mode.buttons.element(boundBy: 1).tap()
    }

    @MainActor
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ADEV-1449 \(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func note(_ name: String) {
        let text = XCTAttachment(string: app.debugDescription)
        text.name = "ADEV-1449 \(name)"
        text.lifetime = .keepAlways
        add(text)
    }
}
