import XCTest

/// ADEV-750: select several tasks by touch. Long-press a row, choose Select, then each tap adds
/// or removes a task; with nothing selected a tap opens the task again. Driven in the running app
/// because this is a gesture: the rule tests cannot show the long-press menu or the tap.
final class TouchSelectionUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestLaunch.makeApp()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    /// Whether the row reads as selected. The trait is stamped on the row's pieces, as its
    /// identifier is, so ask them.
    @MainActor
    private func isSelected(_ row: XCUIElement) -> Bool {
        row.descendants(matching: .any)
            .matching(identifier: UITestLaunch.taskRowIdentifier)
            .allElementsBoundByIndex
            .contains { $0.isSelected }
    }

    @MainActor
    private func waitForSelected(_ row: XCUIElement, _ expected: Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isSelected(row) == expected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return isSelected(row) == expected
    }

    @MainActor
    private func chooseFromLongPressMenu(_ row: XCUIElement, _ title: String) throws {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
        let item = app.buttons[title]
        guard item.waitForExistence(timeout: 5) else {
            add(XCTAttachment(screenshot: app.screenshot()))
            throw UITestFailure("The long-press menu has no \(title)")
        }
        item.tap()
    }

    @MainActor
    func testADEV750_longPressSelect_thenTapsAddAndRemove_andDeselectAllReturnsTapToOpen() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app), UITestLaunch.waitForFirstVisibleRow(app) != nil else {
            throw UITestFailure("Task list with rows not visible")
        }
        let rows = UITestLaunch.visibleRows(app)
        guard rows.count >= 2 else { throw XCTSkip("needs two task rows on screen") }
        let first = rows[0], second = rows[1]

        try chooseFromLongPressMenu(first, "Select")
        XCTAssertTrue(waitForSelected(first, true), "Select selects the pressed row")

        UITestLaunch.tapCenter(second)
        XCTAssertTrue(waitForSelected(second, true), "a tap adds a row while something is selected")
        XCTAssertFalse(UITestLaunch.taskDetailHeader(app).exists, "and does not open it")

        UITestLaunch.tapCenter(second)
        XCTAssertTrue(waitForSelected(second, false), "a second tap removes it")

        try chooseFromLongPressMenu(first, "Deselect All")
        XCTAssertTrue(waitForSelected(first, false), "Deselect All empties the selection")

        UITestLaunch.tapCenter(first)
        XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "with nothing selected a tap opens the task")
    }
}
