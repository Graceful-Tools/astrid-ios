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
        app = try UITestLaunch.openWaitingPrompt(orientation)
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
