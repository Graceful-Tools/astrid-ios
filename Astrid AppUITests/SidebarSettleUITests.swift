import XCTest

/// ADEV-1161, in the running app with no account: the sidebar rises into place and stops there.
///
/// NOT a reproduction of the reported jump: on the simulator (iOS 27.2) these passed on the code
/// the report was made against. They hold the motion the report asks for, frame by frame, from the
/// app's own record of what it drew (`SidebarMotionTrace`).
final class SidebarSettleUITests: XCTestCase {

    private struct Frame { let ms: Double, rowTop: Double }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.sidebarTraceArgument, UITestLaunch.longSidebarArgument]
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        return app
    }

    /// The row only ever moves up, to where it stops: never past its place and back.
    @MainActor
    private func assertRisesOnce(_ app: XCUIApplication, _ way: String) {
        let report = app.descendants(matching: .any).matching(identifier: UITestLaunch.sidebarTraceIdentifier).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 6), "\(way): the opening was not recorded")
        let raw = report.value as? String ?? ""
        let frames = raw.split(separator: ";").compactMap { sample -> Frame? in
            let values = sample.split(separator: ",").compactMap { Double($0) }
            return values.count == 5 ? Frame(ms: values[0], rowTop: values[1]) : nil
        }
        guard frames.count > 20, let first = frames.first, let last = frames.last else {
            return XCTFail("\(way): only \(frames.count) frames recorded")
        }
        XCTAssertGreaterThan(first.rowTop, last.rowTop + 10, "\(way): the sidebar did not rise")
        for (before, after) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThan(after.rowTop, before.rowTop + 1, "\(way): fell back at \(after.ms) ms: \(raw)")
            XCTAssertGreaterThan(after.rowTop, last.rowTop - 1, "\(way): went past its place at \(after.ms) ms: \(raw)")
        }
    }

    @MainActor
    func test_ADEV1161_theSidebarRisesIntoPlaceWithoutAJump() throws {
        let app = launch()
        app.buttons["taskList.menu"].firstMatch.tap()
        assertRisesOnce(app, "menu")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)  // the closing spring
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
        assertRisesOnce(app, "swipe")
    }
}
