import XCTest

/// The side list in the running app, with no account: it rises into place, stops there, and stops
/// at the same place every time (ADEV-1161, ADEV-1168). Judged frame by frame from the app's own
/// record of what it drew (`SidebarMotionTrace`), which each test attaches.
final class SidebarSettleUITests: XCTestCase {

    private struct Frame { let ms, rowTop, offset, inset: Double }

    /// Half a point is rounding; the bug was 35.
    private static let tolerance = 1.0
    /// How far the first frame may drop while the keyboard starts to leave; no other frame.
    private static let keyboardNudge = 2.0

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.sidebarTraceArgument, UITestLaunch.longSidebarArgument]
            + UITestLaunch.onScreenKeyboardArguments + arguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        return app
    }

    @MainActor
    private func tapMenu(_ app: XCUIApplication) {
        app.buttons["taskList.menu"].firstMatch.tap()
    }

    /// The strip of content left beside the open drawer.
    @MainActor
    private func tapOutside(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    /// Past the closing spring and the scroll back to the top.
    private func settle() { Thread.sleep(forTimeInterval: 1) }

    @MainActor
    private func scrollSidebarDown(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.25)))
    }

    /// The last opening's frames, attached to the result under `way`.
    @MainActor
    private func opening(_ app: XCUIApplication, _ way: String) throws -> [Frame] {
        let report = app.descendants(matching: .any).matching(identifier: UITestLaunch.sidebarTraceIdentifier).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 6), "\(way): the opening was not recorded")
        let raw = report.value as? String ?? ""
        let attachment = XCTAttachment(string: raw)
        attachment.name = way
        attachment.lifetime = .keepAlways
        add(attachment)
        let frames = raw.split(separator: ";").compactMap { sample -> Frame? in
            let values = sample.split(separator: ",").compactMap { Double($0) }
            return values.count == 5
                ? Frame(ms: values[0], rowTop: values[1], offset: values[3], inset: values[4]) : nil
        }
        guard frames.count > 20 else { throw UITestFailure("\(way): only \(frames.count) frames recorded") }
        return frames
    }

    /// The row only ever moves up, to where it stops: never past its place and back. Opened over the
    /// keyboard, the keyboard starting to leave nudges the first drawn frame down a point before the
    /// rise (1.03 and 1.06 pt in CI, ADEV-1577): `overKeyboard` allows that one frame a little more.
    private func assertRisesOnce(_ frames: [Frame], _ way: String, overKeyboard: Bool = false) {
        guard let first = frames.first, let last = frames.last else { return }
        XCTAssertGreaterThan(first.rowTop, last.rowTop + 10, "\(way): the sidebar did not rise")
        var steps = Array(zip(frames, frames.dropFirst()))
        if overKeyboard, let (before, after) = steps.first {
            steps.removeFirst()
            XCTAssertLessThan(after.rowTop, before.rowTop + Self.keyboardNudge, "\(way): fell on the first frame")
        }
        let fell = steps.first { $1.rowTop >= $0.rowTop + Self.tolerance }
        XCTAssertNil(fell, "\(way): fell back")
        let past = frames.first { $0.rowTop <= last.rowTop - Self.tolerance }
        XCTAssertNil(past, "\(way): went past its place, \(last.rowTop)")
    }

    private func assertSettles(_ frames: [Frame], at place: Double, _ way: String) {
        guard let last = frames.last else { return }
        XCTAssertEqual(last.rowTop, place, accuracy: Self.tolerance,
                       "\(way): the first row settled at \(last.rowTop), not \(place); offset \(last.offset), top inset \(last.inset)")
    }

    @MainActor
    func test_ADEV1161_theSidebarRisesIntoPlaceWithoutAJump() throws {
        let app = launch()
        tapMenu(app)
        assertRisesOnce(try opening(app, "menu"), "menu")

        tapOutside(app)
        settle()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
        assertRisesOnce(try opening(app, "swipe"), "swipe")
    }

    /// Closed while scrolled down, by each way of closing it, the side list opens at its real top.
    @MainActor
    func test_ADEV1168_theSideListReopensAtItsTopAfterClosingScrolledDown() throws {
        let app = launch()
        tapMenu(app)
        let place = try XCTUnwrap(try opening(app, "first").last?.rowTop)

        let closings: [(String, () -> Void)] = [
            ("tapped outside", { self.tapOutside(app) }),
            ("dragged shut", {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)))
            }),
            // Whichever list the scroll left mid-screen; selecting it scrolls to the top as well.
            ("list picked", { app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap() })
        ]
        for (way, close) in closings {
            scrollSidebarDown(app)
            settle()
            close()
            settle()
            tapMenu(app)
            let frames = try opening(app, way)
            assertSettles(frames, at: place, way)
            assertRisesOnce(frames, way)
        }
    }

    /// Opened over quick add's keyboard, which goes away as the drawer opens, then closed.
    @MainActor
    func test_ADEV1168_theSideListReopensAtItsTopAfterOpeningOverTheKeyboard() throws {
        let app = launch()
        tapMenu(app)
        let place = try XCTUnwrap(try opening(app, "first").last?.rowTop)
        tapOutside(app)
        settle()

        XCTAssertTrue(UITestLaunch.focusQuickAdd(app), "quick add never took focus")
        UITestLaunch.dismissKeyboardTip(app)
        tapMenu(app)
        let over = try opening(app, "over the keyboard")
        assertSettles(over, at: place, "over the keyboard")
        assertRisesOnce(over, "over the keyboard", overKeyboard: true)
        tapOutside(app)
        settle()
        tapMenu(app)
        let after = try opening(app, "after the keyboard")
        assertSettles(after, at: place, "after the keyboard")
        assertRisesOnce(after, "after the keyboard")
    }

    /// Reopened while it is still closing and still scrolling back: it ends at its top.
    @MainActor
    func test_ADEV1161_theSideListReopenedWhileClosingEndsAtItsTop() throws {
        let delays = ["0.05", "0.1", "0.2", "0.3", "0.4"]
        let app = launch([UITestLaunch.sidebarReopenArgument, delays.joined(separator: ",")])
        tapMenu(app)
        let place = try XCTUnwrap(try opening(app, "first").last?.rowTop)
        for delay in delays {
            scrollSidebarDown(app)
            settle()
            tapOutside(app)
            // The last opening's report goes when the reopening starts; wait out its recording.
            Thread.sleep(forTimeInterval: 3)
            assertSettles(try opening(app, "reopened after \(delay)"), at: place, "reopened after \(delay)")
        }
    }
}
