import XCTest

/// No swipe deletes a task (ADEV-1262, core D80): it was confused with the swipe that opens the
/// sidebar, and tasks were lost. In the running app, with no account and no network.
final class TaskRowSwipeUITests: XCTestCase {

    private static let title = "Keep me"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func test_ADEV1262_swipingATaskRowNeverDeletesIt() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += UITestLaunch.onScreenKeyboardArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")

        XCTAssertTrue(UITestLaunch.focusQuickAdd(app), "quick add never took focus")
        XCTAssertTrue(UITestLaunch.tapKeys(Self.title, in: app), "the keyboard is missing a key")
        UITestLaunch.quickAddField(app).typeText("\n")
        XCTAssertNotNil(UITestLaunch.waitForCreatedTask(app, titled: Self.title, timeout: 10),
                        "the task was never added")
        UITestLaunch.putQuickAddKeyboardAway(app)

        // Part of the way: this used to rest open on a Delete button.
        let row = try XCTUnwrap(UITestLaunch.waitForCreatedTask(app, titled: Self.title))
        drag(row.frame, by: -110, in: app)
        XCTAssertFalse(app.buttons["Delete"].firstMatch.waitForExistence(timeout: 2),
                       "a swipe on a task row offers Delete")

        // All the way: this used to delete the task at once.
        let width = app.windows.firstMatch.frame.width
        let resting = try XCTUnwrap(UITestLaunch.waitForCreatedTask(app, titled: Self.title))
        let midY = resting.frame.midY
        drag(CGRect(x: width - 40, y: midY, width: 0, height: 0), by: -(width - 60), in: app)
        XCTAssertFalse(UITestLaunch.waitForDisappearance(resting, timeout: 3), "a full swipe deleted the task")
    }

    /// Drag sideways from the middle of `frame`.
    @MainActor
    private func drag(_ frame: CGRect, by distance: CGFloat, in app: XCUIApplication) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: frame.midX, dy: frame.midY)).press(
            forDuration: 0.05,
            thenDragTo: origin.withOffset(CGVector(dx: frame.midX + distance, dy: frame.midY)),
            withVelocity: .default, thenHoldForDuration: 0.1)
    }
}
