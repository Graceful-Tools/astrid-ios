import XCTest

/// ADEV-1446, in the running app on an iPad, with no account: a modal stands in the middle of the
/// room a docked keyboard leaves, all of it above the keys, and goes back to the middle of the
/// window when the keyboard goes. A floating keyboard does not resize it.
final class iPadModalKeyboardUITests: XCTestCase {

    private var app: XCUIApplication!

    /// How far a modal's middle may be from the middle of its room. The status bar's inset, which
    /// UIKit keeps clear at the top, moves it by half its height.
    private let centreTolerance: CGFloat = 24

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
        try checkModal(named: "new list, landscape", field: "listEdit.name", button: "listEdit.save")
    }

    @MainActor
    func test_ADEV1446_theNewListSheetFitsAboveTheKeyboard_portrait() throws {
        try openNewList(.portrait)
        try checkModal(named: "new list, portrait", field: "listEdit.name", button: "listEdit.save")
    }

    /// The one that had detents, and has its buttons at the bottom.
    @MainActor
    func test_ADEV1446_theWaitingPromptFitsAboveTheKeyboard_landscape() throws {
        app = try UITestLaunch.openWaitingPrompt(.landscapeLeft)
        try checkModal(named: "waiting, landscape", field: "waiting.prompt.search", button: "waiting.prompt.confirm")
    }

    @MainActor
    func test_ADEV1446_theWaitingPromptFitsAboveTheKeyboard_portrait() throws {
        app = try UITestLaunch.openWaitingPrompt(.portrait)
        try checkModal(named: "waiting, portrait", field: "waiting.prompt.search", button: "waiting.prompt.confirm")
    }

    // MARK: - The check

    @MainActor
    private func checkModal(named name: String, field: String, button: String) throws {
        XCTAssertTrue(element(field).waitForExistence(timeout: 10), "no field in the modal")
        Thread.sleep(forTimeInterval: 1)
        let window = app.windows.firstMatch.frame
        let rest = try modalFrame(holding: field, "\(name), at rest")
        XCTAssertEqual(rest.midY, window.midY, accuracy: centreTolerance, "\(name): not centred at rest, \(rest)")

        element(field).tap()
        try requireOnScreenKeyboard()
        XCTAssertTrue(UITestLaunch.dockKeyboard(app), "the keyboard would not dock")
        Thread.sleep(forTimeInterval: 1)
        let docked = try modalFrame(holding: field, "\(name), docked keyboard")
        let keyboardTop = try dockedKeyboardTop()
        XCTAssertLessThanOrEqual(docked.maxY, keyboardTop, "\(name): \(docked) runs behind the keyboard at \(keyboardTop)")
        XCTAssertGreaterThanOrEqual(docked.minY, window.minY, "\(name): \(docked) runs off the top")
        XCTAssertEqual(docked.midY, keyboardTop / 2, accuracy: centreTolerance,
                       "\(name): \(docked) is not in the middle of the room above \(keyboardTop)")
        for identifier in [field, button] {
            XCTAssertTrue(docked.contains(element(identifier).frame),
                          "\(name): \(identifier) at \(element(identifier).frame) is cut off by \(docked)")
        }

        continueAfterFailure = true  // the rest are separate answers, each worth having
        hideKeyboard()
        XCTAssertNil(UITestLaunch.onScreenKeyboardFrame(app), "the keyboard would not go")
        let gone = try modalFrame(holding: field, "\(name), keyboard gone")
        // The hide key leaves the field focused and a tucked-away bar at the bottom (81pt measured,
        // iPadOS 27.2), which UIKit keeps clear: the modal is half of that higher than at rest.
        XCTAssertEqual(gone.height, rest.height, accuracy: 2, "\(name): the modal did not grow back: \(gone)")
        XCTAssertEqual(gone.midY, rest.midY, accuracy: 48, "\(name): the modal did not go back: \(gone)")

        // Last, because the simulator often misses the pinch that docks a floating keyboard again.
        element(field).tap()
        try requireOnScreenKeyboard()
        XCTAssertTrue(UITestLaunch.floatKeyboard(app), "the keyboard would not float")
        Thread.sleep(forTimeInterval: 1)
        let floating = try modalFrame(holding: field, "\(name), floating keyboard")
        // Its full size. UIKit may leave one that fitted above the docked keyboard at that place.
        XCTAssertEqual(floating.height, rest.height, accuracy: 2, "\(name): a floating keyboard resized the modal: \(floating)")
        XCTAssertGreaterThanOrEqual(floating.minY, docked.minY - 2, "\(name): too high under a floating keyboard: \(floating)")
        XCTAssertLessThanOrEqual(floating.minY, rest.minY + 2, "\(name): too low under a floating keyboard: \(floating)")
    }

    /// Puts the keyboard away with its own key, as a person does.
    @MainActor
    private func hideKeyboard() {
        let hide = app.keyboards.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hide keyboard'")).firstMatch
        if hide.waitForExistence(timeout: 2) { hide.tap() }
        Thread.sleep(forTimeInterval: 1.5)
    }

    // MARK: - Getting there

    @MainActor
    private func openNewList(_ orientation: UIDeviceOrientation) throws {
        XCUIDevice.shared.orientation = orientation
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += UITestLaunch.onScreenKeyboardArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        let menu = app.buttons["taskList.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "no hamburger")
        let addList = element("sidebar.addList")
        // Portrait keeps the picker in a drawer, whose closed content is still in the tree.
        if orientation == .portrait || !addList.waitForExistence(timeout: 3) {
            menu.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(addList.waitForExistence(timeout: 5), "no add-list button")
        UITestLaunch.tapCenter(addList)
    }

    // MARK: - Reading the screen

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The modal's own frame. UIKit puts a "PopoverDismissRegion" behind a sheet, and the sheet is
    /// the element beside it. A picture and the number go with the run.
    @MainActor
    private func modalFrame(holding identifier: String, _ name: String) throws -> CGRect {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ADEV-1446 \(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let frame = Self.modal(in: try app.snapshot(), holding: identifier)
        let keyboard = UITestLaunch.onScreenKeyboardFrame(app)
        let note = XCTAttachment(string: "\(name): modal \(String(describing: frame)), keyboard \(String(describing: keyboard))")
        note.name = "ADEV-1446 frame \(name)"
        note.lifetime = .keepAlways
        add(note)
        return try XCTUnwrap(frame, "\(name): no modal holds \(identifier)")
    }

    private static func modal(in node: XCUIElementSnapshot, holding identifier: String) -> CGRect? {
        if let region = node.children.firstIndex(where: { $0.identifier == "PopoverDismissRegion" }),
           let sheet = node.children[(region + 1)...].first(where: { holds($0, identifier) }) {
            return modal(in: sheet, holding: identifier) ?? sheet.frame
        }
        return node.children.lazy.compactMap { modal(in: $0, holding: identifier) }.first
    }

    private static func holds(_ node: XCUIElementSnapshot, _ identifier: String) -> Bool {
        node.identifier == identifier || node.children.contains { holds($0, identifier) }
    }

    /// The top of a docked keyboard with its bar of suggestions, which the Keyboard element leaves out.
    @MainActor
    private func dockedKeyboardTop() throws -> CGFloat {
        let keyboard = try XCTUnwrap(UITestLaunch.onScreenKeyboardFrame(app), "no keyboard")
        let bar = element("SystemInputAssistantView")
        return bar.exists && bar.frame.height > 1 ? min(keyboard.minY, bar.frame.minY) : keyboard.minY
    }

    /// A simulator that minimises the keyboard for a hardware one draws none (ADEV-1163).
    @MainActor
    private func requireOnScreenKeyboard() throws {
        let deadline = Date().addingTimeInterval(5)
        while UITestLaunch.onScreenKeyboardFrame(app) == nil {
            guard Date() < deadline else {
                throw UITestFailure("No on-screen keyboard. Erasing the simulator resets that (ADEV-1163)")
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }
}
