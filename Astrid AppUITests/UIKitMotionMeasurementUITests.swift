import UIKit
import XCTest

/// ADEV-1027: what UIKit does where the app hands it a transition without setting a number. Core's
/// `docs/CONTRACTS.md` → *Interaction and motion* marked these "to measure"; this suite measures
/// them in the running app, with no account (the welcome screen's "Use without account").
///
/// HOW, AND HOW FINE. An XCUITest action (`tap`, `press`) returns only once the app is idle again,
/// animations included, so a transition cannot be watched frame by frame from here. What can be
/// measured is how long an action takes: a tap that pushes the details, less a tap on the status
/// bar of a list already at the top (which starts nothing), is the push. Each is the median of a
/// few runs, and the resolution is tens of milliseconds, so the results are reported rounded.
/// Thresholds are found by stepping: drags held still at the end (no throw) to a series of
/// distances, presses of a series of lengths. Each value goes to the log as `ADEV1027 <key>=<value>`
/// and into an attachment, and is asserted only to lie in a sane range.
final class UIKitMotionMeasurementUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            throw XCTSkip("Measures the compact layout's push and sheet; run it on an iPhone simulator.")
        }
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Setup

    /// No account, one local task to open.
    @MainActor
    private func launchWithATask() throws -> XCUIElement {
        app = UITestLaunch.makeApp(offline: true)
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        guard UITestLaunch.waitForTaskList(app, timeout: 20) else {
            attach("no task list")
            throw UITestFailure("the task list never appeared")
        }
        if let row = existingRow() { return row }
        guard UITestLaunch.focusQuickAdd(app) else { throw UITestFailure("quick add took no focus") }
        UITestLaunch.quickAddField(app).typeText("Motion probe\n")
        guard let row = UITestLaunch.waitForFirstVisibleRow(app, timeout: 10),
              row.identifierIsTaskRow(in: app) else {
            attach("no row")
            throw UITestFailure("the new task never showed as a row")
        }
        UITestLaunch.putQuickAddKeyboardAway(app)
        return row
    }

    @MainActor
    private func existingRow() -> XCUIElement? {
        let rows = app.cells.containing(.any, identifier: UITestLaunch.taskRowIdentifier).allElementsBoundByIndex
        return rows.first
    }

    @MainActor
    private var detailHeader: XCUIElement { UITestLaunch.taskDetailHeader(app) }

    /// A tap that starts nothing: the status bar, with the list at its top.
    @MainActor
    private var inertPoint: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.015))
    }

    // MARK: - Recording

    private var results: [String] = []

    private func record(_ key: String, _ value: String) {
        let line = "ADEV1027 \(key)=\(value)"
        print(line)
        NSLog("%@", line)
        results.append(line)
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func attachResults(_ name: String) {
        let text = XCTAttachment(string: results.joined(separator: "\n"))
        text.name = name
        text.lifetime = .keepAlways
        add(text)
    }

    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    /// How long `action` blocks: XCUITest returns after the app (and its animations) go idle.
    @MainActor
    private func timed(_ action: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        action()
        return CFAbsoluteTimeGetCurrent() - start
    }

    @MainActor
    private func baselineTap(runs: Int = 5) -> Double {
        var times: [Double] = []
        for _ in 0..<runs { times.append(timed { inertPoint.tap() }) }
        let base = Self.median(times)
        record("baseline-tap-ms", "\(Self.ms(base)) (runs \(times.map { Self.ms($0) }))")
        return base
    }

    @MainActor
    private func closeDetail() {
        let back = app.buttons[TaskDetailHeaderIdentifiers.back]
        if back.exists { back.tap() } else { UITestLaunch.swipeBackFromLeftEdge(app) }
        UITestLaunch.waitForDisappearance(detailHeader)
    }

    // MARK: - Navigation push and pop

    /// The push's duration, the back button's pop, and the interactive pop's commit point.
    @MainActor
    func test_ADEV1027_navigationPushAndInteractivePop() throws {
        let row = try launchWithATask()
        let base = baselineTap()

        var pushes: [Double] = [], pops: [Double] = []
        for _ in 0..<3 {
            pushes.append(timed { UITestLaunch.tapCenter(row) })
            XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "the tap should push the details")
            let back = app.buttons[TaskDetailHeaderIdentifiers.back]
            XCTAssertTrue(back.waitForExistence(timeout: 5), "the details' back control")
            pops.append(timed { back.tap() })
            XCTAssertTrue(UITestLaunch.waitForDisappearance(detailHeader), "back should pop")
        }
        let push = Self.median(pushes) - base
        let pop = Self.median(pops) - base
        record("push-ms", "\(Self.ms(push)) (raw \(pushes.map { Self.ms($0) }) less baseline)")
        record("pop-button-ms", "\(Self.ms(pop)) (raw \(pops.map { Self.ms($0) }) less baseline)")

        // The interactive pop, released with no throw: the drag goes down on the edge, moves
        // slowly to a fraction of the width and holds there, so only its position decides.
        let width = app.windows.firstMatch.frame.width
        var lastHeld: Double?
        var firstCommitted: Double?
        for fraction in [0.30, 0.40, 0.45, 0.50, 0.55, 0.60, 0.70, 0.85] {
            if !detailHeader.exists {
                UITestLaunch.tapCenter(row)
                XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "re-open the details")
            }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01 + fraction, dy: 0.5))
            var settle = 0.0
            settle = timed {
                start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            }
            let committed = UITestLaunch.waitForDisappearance(detailHeader, timeout: 2)
            record("interactive-pop-\(Int(fraction * 100))pct", committed ? "committed" : "cancelled")
            if committed {
                firstCommitted = fraction
                record("interactive-pop-gesture-ms-at-\(Int(fraction * 100))pct", "\(Self.ms(settle))")
                break
            }
            lastHeld = fraction
        }
        record("interactive-pop-commit", "between \(lastHeld.map { "\($0)" } ?? "-") and "
               + "\(firstCommitted.map { "\($0)" } ?? "-") of the width (\(Int(width)) pt)")
        attachResults("ADEV-1027 navigation")

        XCTAssertGreaterThan(push, 0.15, "a push takes visible time")
        XCTAssertLessThan(push, 1.2, "a push is under a second")
        XCTAssertNotNil(firstCommitted, "a held drag across most of the width pops")
    }

    // MARK: - Sheets

    /// The composer's options sheet: its present, the backdrop's dim, and the drag-to-dismiss point.
    @MainActor
    func test_ADEV1027_sheetPresentDimAndDragToDismiss() throws {
        _ = try launchWithATask()
        let base = baselineTap()
        let field = UITestLaunch.quickAddField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the quick-add field")
        // The options button is the 34-point checkbox to the field's left (QuickAddTaskView).
        let frame = field.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let options = origin.withOffset(CGVector(dx: frame.minX - 12 - 17, dy: frame.midY))
        let priority = app.staticTexts["Priority"]

        // A white spot of the list behind the sheet, before and with the sheet up.
        let probe = CGPoint(x: 0.5, y: 0.12)
        let before = luminance(at: probe)

        var presents: [Double] = [], dims: [Double] = [], sheetTop: CGFloat = 0
        for run in 0..<3 {
            presents.append(timed { options.tap() })
            guard priority.waitForExistence(timeout: 5) else {
                attach("no options sheet")
                throw UITestFailure("the options sheet did not open")
            }
            if run == 0 { attach("options sheet up") }
            let with = luminance(at: probe)
            if before > 0.05 { dims.append(1 - with / before) }
            sheetTop = sheetTopEdge()
            dismissSheet(priority)
        }
        let present = Self.median(presents) - base
        record("sheet-present-ms", "\(Self.ms(present)) (raw \(presents.map { Self.ms($0) }) less baseline)")
        record("sheet-backdrop-luminance", "before \(String(format: "%.3f", before)), dims \(dims.map { String(format: "%.3f", $0) })")
        let dim = Self.median(dims)
        record("sheet-backdrop-dim", String(format: "%.2f", dim))

        // Drag the sheet down from its grabber, held still before release, to a series of
        // fractions of its height, and see which closes it.
        let screenHeight = app.windows.firstMatch.frame.height
        let sheetHeight = screenHeight - sheetTop
        record("sheet-height-pt", "\(Int(sheetHeight)) of \(Int(screenHeight)) (top \(Int(sheetTop)))")
        var lastHeld: Double?, firstDismissed: Double?
        for fraction in [0.20, 0.30, 0.40, 0.45, 0.50, 0.55, 0.60, 0.70, 0.85] {
            if !priority.exists {
                options.tap()
                XCTAssertTrue(priority.waitForExistence(timeout: 5), "re-open the sheet")
            }
            let grab = origin.withOffset(CGVector(dx: app.windows.firstMatch.frame.midX, dy: sheetTop + 8))
            let to = grab.withOffset(CGVector(dx: 0, dy: sheetHeight * fraction))
            grab.press(forDuration: 0.3, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
            let dismissed = UITestLaunch.waitForDisappearance(priority, timeout: 2)
            record("sheet-drag-\(Int(fraction * 100))pct", dismissed ? "dismissed" : "stayed")
            if dismissed { firstDismissed = fraction; break }
            lastHeld = fraction
        }
        record("sheet-dismiss-threshold", "between \(lastHeld.map { "\($0)" } ?? "-") and "
               + "\(firstDismissed.map { "\($0)" } ?? "-") of the sheet's height (\(Int(sheetHeight)) pt)")
        attachResults("ADEV-1027 sheet")

        XCTAssertGreaterThan(present, 0.15, "a sheet takes visible time to rise")
        XCTAssertLessThan(present, 1.2, "a sheet rises in under a second")
        XCTAssertNotNil(firstDismissed, "a held drag most of the way down closes the sheet")
    }

    /// Where the sheet's top edge is, near enough to grab it: its first row (Who's "Unassigned",
    /// with no account) less the sheet's padding and grabber above it, 56 pt as measured from the
    /// screenshot on iPhone 17. An estimate, used as the place to start a drag (just under the
    /// grabber) and for the height the drag fractions are of.
    @MainActor
    private func sheetTopEdge() -> CGFloat {
        let firstRow = app.staticTexts["Unassigned"]
        guard firstRow.exists else { return 280 }
        return max(firstRow.frame.minY - 56, 60)
    }

    @MainActor
    private func dismissSheet(_ marker: XCUIElement) {
        // Above the sheet, on the dimmed list: a tap there closes it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        if !UITestLaunch.waitForDisappearance(marker, timeout: 3) {
            app.swipeDown()
            UITestLaunch.waitForDisappearance(marker, timeout: 3)
        }
    }

    /// Mean luminance of a 9×9 patch of the screen around a normalised point.
    @MainActor
    private func luminance(at point: CGPoint) -> Double {
        let image = XCUIScreen.main.screenshot().image
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width, height = cg.height
        let cx = Int(point.x * CGFloat(width)), cy = Int(point.y * CGFloat(height))
        let side = 9
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        // Draw the image so the patch lands at the context's origin (CG's origin is bottom-left).
        let rect = CGRect(x: -(cx - side / 2), y: -(height - cy - side / 2 - 1), width: width, height: height)
        context.draw(cg, in: rect)
        var total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            total += 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        return total / Double(side * side)
    }

    // MARK: - Context menu

    /// The shortest press that opens a row's context menu.
    @MainActor
    func test_ADEV1027_contextMenuPressDuration() throws {
        let row = try launchWithATask()
        let select = app.buttons["Select"]
        var lastShort: Double?, firstOpened: Double?
        // First run (iOS 27.2, iPhone 17): 350 ms no menu, 400 ms opened; so step finely between.
        for duration in [0.30, 0.35, 0.36, 0.37, 0.38, 0.39, 0.40, 0.45, 0.60, 1.0] {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).press(forDuration: duration)
            let opened = select.waitForExistence(timeout: 1.5)
            record("context-menu-press-\(Self.ms(duration))ms", opened ? "opened" : "no menu")
            if opened {
                firstOpened = duration
                attach("context menu at \(Self.ms(duration)) ms")
                inertPoint.tap()
                UITestLaunch.waitForDisappearance(select, timeout: 3)
                break
            }
            lastShort = duration
            // Too short to be a long press is a tap, which pushes the details.
            if detailHeader.waitForExistence(timeout: 1) { closeDetail() }
        }
        record("context-menu-press", "between \(lastShort.map { Self.ms($0) }.map { "\($0)" } ?? "-") and "
               + "\(firstOpened.map { Self.ms($0) }.map { "\($0)" } ?? "-") ms")
        attachResults("ADEV-1027 context menu")
        XCTAssertNotNil(firstOpened, "a one-second press opens the context menu")
    }
}

private extension XCUIElement {
    /// True when this cell holds a task row (not a sidebar cell from the fallback).
    @MainActor
    func identifierIsTaskRow(in app: XCUIApplication) -> Bool {
        descendants(matching: .any).matching(identifier: UITestLaunch.taskRowIdentifier).firstMatch.exists
    }
}
