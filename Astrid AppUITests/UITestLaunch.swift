//  UITestLaunch.swift
//  How the UI suite launches the app, signed in (tasks 44a9cea5, b7fd8f70).
//
//  THE FLAG. The launch arguments were wrong for months: every test passed `--uitesting` while
//  the app checked `-uiTesting`, so the six protections that keep a test run off Jon's real
//  account never engaged. The runner and the app now agree, and this is the only place the
//  suite spells it — a second literal is exactly how they drifted apart before.
//
//  THE CREDENTIAL, AND WHY IT IS NOT AN ENVIRONMENT VARIABLE. The first attempt read the
//  session from `ASTRID_UITEST_COOKIE` in the runner's environment. That never worked, and it
//  failed silently: measured 2026-08-16, a probe test printed `(absent)` for BOTH the plain
//  variable exported into `xcodebuild`'s shell and the documented `TEST_RUNNER_`-prefixed build
//  setting. xcodebuild does not forward either to the xctrunner process on this toolchain. So
//  no cookie was ever injected, the app launched signed out, and every test that needed an
//  account skipped itself — while the suite reported SUCCEEDED. The account existed; nothing
//  was using it.
//
//  What does work is a file inside the test bundle. `scripts/run-tests.sh --ui` mints a session
//  and writes `UITestSession.plist` next to this file; the synchronized group copies it into
//  the bundle; this reads it back. The file is gitignored and rewritten every run, because a
//  NextAuth session expires after 30 days and a committed token would stop working in a way
//  that looks exactly like the skip it replaced.
//
//  The environment is still checked first, so running from Xcode with a scheme variable set
//  keeps working, and so a future toolchain that does forward it needs no change here.

import Foundation
import XCTest

enum UITestLaunch {

    /// The flag the app recognises. Must match `UITestSession.flags`.
    static let flag = "-uiTesting"

    /// Launch argument the app reads the session from. Must match `UITestSession.cookieArgument`.
    static let cookieArgument = "-uiTestSessionCookie"

    /// Environment variable carrying the test account's session cookie.
    static let cookieKey = "ASTRID_UITEST_COOKIE"

    /// The session this run was given, or nil when it was given none. Read by
    /// `UITestSessionResource`, which the Mac suite shares (AITD-529).
    ///
    /// Mint one with:
    ///
    ///     cd ../astrid-web && npx tsx scripts/uitest-account.ts --run <id>
    ///
    /// `npm run test:ui` does it for you.
    static var sessionCookie: String? { UITestSessionResource.sessionCookie }

    /// This run's seeded fixtures by id, or nil on the shared-account path (AITD-527).
    static var fixtures: UITestFixtures? { UITestSessionResource.fixtures }

    /// The server the app under test — and `UITestAPI` — talks to (AITD-527). Production unless
    /// the runner wrote a `baseURL`, which the app receives as `-uiTestBaseURL`.
    static var baseURL: String { UITestSessionResource.baseURL }

    static let productionBaseURL = UITestSessionResource.productionBaseURL
    static let baseURLArgument = "-uiTestBaseURL"

    /// Points every request at an address nothing answers. Must match `UITestSession.offlineArgument`.
    static let offlineArgument = "-uiTestOffline"
    /// Reopens one scratch cache across launches. Must match `UITestSession.cacheNameArgument`.
    static let cacheNameArgument = "-uiTestCacheName"
    /// Opens the app on an empty project's board. Must match `UITestSession.projectBoardArgument`.
    static let projectBoardArgument = "-uiTestProjectBoard"
    /// Puts a list and three tasks in that project. Must match `UITestProjectTasks`.
    static let projectTasksArgument = "-uiTestProjectTasks"
    /// Gives that project two lists, three tasks and a view that saves. Must match `UITestProject.argument`.
    static let projectFiltersArgument = "-uiTestProjectFilters"
    /// Records the sidebar's opening, frame by frame (ADEV-1161). Must match `SidebarMotionTrace`.
    static let sidebarTraceArgument = "-uiTestSidebarTrace"
    static let sidebarTraceIdentifier = "uitest.sidebarTrace"
    /// Reopens the sidebar while it is still closing. Must match `SidebarMotionTrace.reopenArgument`.
    static let sidebarReopenArgument = "-uiTestSidebarReopen"
    /// Fills the sidebar past one screen. Must match `UITestSession.longSidebarArgument`.
    static let longSidebarArgument = "-uiTestLongSidebar"
    /// Puts a project in the sidebar. Must match `UITestSession.sidebarProjectArgument`.
    static let sidebarProjectArgument = "-uiTestSidebarProject"
    /// The stand-in project's id. Must match `UITestSession.projectBoardId`.
    static let standInProjectId = "ui-test-board"
    /// Signs a stand-in person in, with a list in a project. Must match `UITestProjectPeople`.
    static let projectPeopleArgument = "-uiTestProjectPeople"
    /// With it, that person is an admin of the project and has no seat on the list. Must match `UITestProjectPeople`.
    static let projectAdminArgument = "-uiTestProjectAdmin"
    /// Draws the voice mics, which a simulator has no speech for. Must match `UITestSession.micArgument`.
    static let micArgument = "-uiTestMic"
    /// Fills the bell's list with rows that open one task. Must match `UITestSession.notificationsArgument`.
    static let notificationsArgument = "-uiTestNotifications"
    /// With it, a mention in this list's messages comes first. Must match `UITestSession.notificationsChatArgument`.
    static let notificationsChatArgument = "-uiTestNotificationsChat"
    /// Fills My Tasks' Messages, its last picture that many seconds late. Must match `UITestMessages.argument`.
    static func messagesArgument(late seconds: Int) -> String { "-uiTestMessages=\(seconds)" }
    /// Queues a share in the App Group at launch. Must match `UITestSession.sharePayloadArgument`.
    static let sharePayloadArgument = "-uiTestSharePayload"
    /// Queues one when the app goes to the background. Must match `UITestSession.backgroundSharePayloadArgument`.
    static let backgroundSharePayloadArgument = "-uiTestShareInBackground"

    /// True when this run is expected to be signed in. Tests that assert signed-in behaviour
    /// use this to tell "no credential was supplied" (a fair skip) from "a credential was
    /// supplied and did not work" (a failure, and the bug this file documents).
    static var hasSession: Bool { sessionCookie != nil }

    /// The app runs in English whatever the simulator is set to (AITD-526). The suite finds
    /// controls by identifier, so this is not what keeps it working in Spanish — it is what makes
    /// the few label READS (`UITestStrings`, the menus) mean one thing on every host.
    static let englishArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]

    /// The one way the suite launches the app. Every test target file uses this, so the flag
    /// and the credential cannot drift apart between suites — they already did once, and the
    /// suites that lacked the block skipped for a different reason than the ones that had it.
    static func makeApp(cacheName: String? = nil, offline: Bool = false, sharePayload: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [flag] + englishArguments
        // The Outbox journey's two switches (AITD-528). Must match `UITestSession`.
        if let cacheName { app.launchArguments += [cacheNameArgument, cacheName] }
        if offline { app.launchArguments += [offlineArgument] }
        if let sharePayload { app.launchArguments += [sharePayloadArgument, sharePayload] }
        if let cookie = sessionCookie {
            // Both channels: the argument is what the app reads first, the environment is
            // there because an argument list is visible in `ps` and an environment is not.
            app.launchArguments += [cookieArgument, cookie]
            app.launchEnvironment[cookieKey] = cookie
        }
        if baseURL != productionBaseURL {
            app.launchArguments += [baseURLArgument, baseURL]
        }
        if let fixtures {
            // Not read by the app today; there so a crash log or a screenshot names the run.
            app.launchEnvironment["ASTRID_UITEST_RUN_ID"] = fixtures.runId
        }
        return app
    }

    /// Skips the calling test when there is no session to sign in with, and FAILS it when there
    /// was one and the app is signed out anyway — using the marker that is actually on the
    /// welcome screen.
    ///
    /// Most suites checked `app.buttons["Sign in with Apple"]`, which is NOT on that screen:
    /// the welcome screen offers "Sign in" and "Use without account", and the provider buttons
    /// are one tap further in. So the check returned false on a signed-out app, every test read
    /// that as signed in, and each then skipped one step later with a reason that pointed
    /// somewhere else entirely — "No tasks found" on an account that had never loaded. That is
    /// why the real cause took so long to find, and why the marker lives in one place now.
    @MainActor
    static func skipUnlessSignedIn(_ app: XCUIApplication,
                                   timeout: TimeInterval = 5) throws {
        guard app.buttons[useWithoutAccountIdentifier].waitForExistence(timeout: timeout)
                || app.buttons[signInIdentifier].exists
        else { return }

        // Signed out WITH a session is the app failing to sign in, not a missing precondition.
        // It used to skip here, so only SignedInPreconditionUITests went red and the other
        // ~38 signed-in tests reported green while asserting nothing (AITD-525).
        guard !hasSession else {
            throw UITestFailure("Signed out despite being given a session — see SignedInPreconditionUITests.")
        }
        throw XCTSkip("No test-account session — run `npm run test:ui`, which mints one.")
    }

    /// The welcome screen's two choices. Must match `WelcomeChoiceView`.
    static let useWithoutAccountIdentifier = "login.useWithoutAccount"
    static let signInIdentifier = "login.signIn"

    /// The task list header's title. Must match `TaskListView.standardHeader`.
    static let taskListTitleIdentifier = "taskList.title"

    /// Waits for the task list's header — by identifier, so not the welcome screen's subtitle and
    /// not the words "My Tasks", which are not the words on a Spanish simulator.
    @MainActor
    static func waitForTaskList(_ app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        app.descendants(matching: .any).matching(identifier: taskListTitleIdentifier).firstMatch
            .waitForExistence(timeout: timeout)
    }

    /// Waits until `element` stops existing. The negative of `waitForExistence`, which XCUITest
    /// does not provide — and the thing a fixed sleep before `XCTAssertFalse(x.exists)` was
    /// standing in for.
    @MainActor
    @discardableResult
    static func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    /// Waits until `element`'s label does (or, with `false`, does not) contain `text`. For state
    /// that is only in a label — the date chip — instead of sleeping past the change and reading
    /// it once.
    @MainActor
    @discardableResult
    static func waitForLabel(_ element: XCUIElement, contains text: String, _ expected: Bool = true,
                             timeout: TimeInterval = 10) -> Bool {
        let format = expected ? "exists == true AND label CONTAINS %@"
                              : "exists == true AND NOT (label CONTAINS %@)"
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, text), object: element)
        return XCTWaiter().wait(for: [changed], timeout: timeout) == .completed
    }

    /// Identifier the app stamps on every task row. Must match `TaskRowView`.
    static let taskRowIdentifier = "taskRow"

    /// The task rows on screen — the ROWS, not the pieces inside them.
    ///
    /// SwiftUI stamps `.accessibilityIdentifier` on every accessibility element the row
    /// contains, so matching the identifier alone returned four elements per row and the FIRST
    /// of them is the checkbox:
    ///
    /// ```
    /// Button,     {{24.0, 151.0}, {34.0, 34.0}},  identifier: 'taskRow', label: 'check_box_3'
    /// StaticText, {{70.0, 140.0}, {255.3, 23.0}}, identifier: 'taskRow', label: 'UITEST Fixture — open task 2'
    /// Image,      ...                             identifier: 'taskRow', label: 'number'
    /// StaticText, ...                             identifier: 'taskRow', label: 'UI Test List'
    /// ```
    ///
    /// Tapping the centre of that first match is tapping the checkbox, which COMPLETES the
    /// task — the row's own tap gesture, the one that opens the detail, lives on the list row
    /// around it. A suite that meant "tap a task" was ticking it off instead (task b86c97c5).
    ///
    /// So ask for the cell that CONTAINS a `taskRow` element. That is the row, its centre is
    /// over the title rather than the checkbox, and it still excludes the sidebar's cells,
    /// which is why the identifier was introduced in the first place.
    @MainActor
    static func visibleRows(_ app: XCUIApplication) -> [XCUIElement] {
        let rows = app.cells
            .containing(.any, identifier: taskRowIdentifier)
            .allElementsBoundByIndex
        if !rows.isEmpty { return rows }

        // A row drawn outside a cell — a board card, for one — still has to be findable.
        // Prefer the widest match: of the four elements one row stamps, the widest is the
        // title, never the 34pt checkbox.
        let stamped = app.descendants(matching: .any)
            .matching(identifier: taskRowIdentifier)
            .allElementsBoundByIndex
        if !stamped.isEmpty {
            return stamped.sorted { $0.frame.width > $1.frame.width }
        }

        // Screens with no task rows — the lists screen, for one — still need "the first row on
        // screen". Falling back keeps those callers working rather than making every one of
        // them special-case the identifier.
        return app.cells.allElementsBoundByIndex
    }

    /// Tap the centre of an element.
    ///
    /// A coordinate tap rather than `tap()`, which consults hittability first. Hittability was
    /// once measured as false for EVERY element in this app, and that measurement was written
    /// down here as a fact about the app. It was a fact about the RUN: a modal
    /// "Enable Push Notifications" alert was sitting over the screen, and everything under a
    /// modal reports not-hittable. The app no longer opens that prompt under `-uiTesting`
    /// (task b86c97c5). The coordinate tap stays because it is unambiguous about WHERE it
    /// lands, which is the other half of that bug.
    @MainActor
    static func tapCenter(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// What the web page shows that matches, whatever its type. WebKit reports an element that opens a
    /// dialog (`aria-haspopup="dialog"`: a board card, the time in task details) as neither a button
    /// nor a text, so asking for those two missed a card in plain sight (ADEV-1235). Not the web view
    /// itself, which is named after the page's title before the page has drawn anything.
    @MainActor
    static func webElements(_ app: XCUIApplication, _ predicate: NSPredicate) -> XCUIElementQuery {
        app.webViews.descendants(matching: .any).matching(predicate).matching(
            NSPredicate(format: "elementType != %d", XCUIElement.ElementType.webView.rawValue))
    }

    /// The web list's quick add: "Add a task to <list>", "Add a task...", or "Add task" where the
    /// column is narrow (an iPad in portrait).
    @MainActor
    static func webQuickAddField(_ app: XCUIApplication) -> XCUIElement {
        app.webViews.textViews
            .matching(NSPredicate(format: "placeholderValue BEGINSWITH %@ AND placeholderValue CONTAINS %@",
                                  "Add", "task")).firstMatch
    }

    /// The back-swipe, as a gesture iOS will actually recognise.
    ///
    /// The suite drove it as `press(forDuration: 0.05, thenDragTo:)` starting 5% in from the
    /// left. UIKit's screen-edge pan recogniser refuses that on both counts: it wants the touch
    /// to go DOWN on the edge itself, and a 0.05s press followed by an instant drag reads as a
    /// flick rather than a pan. Measured on iPhone 17 with the detail open (task b86c97c5):
    ///
    ///     fast drag from 5%  → detail still open
    ///     slow drag from 1%, holding at each end → detail dismissed
    ///
    /// So the gesture was the failure, not the navigation — which matters, because the obvious
    /// reading of a failing swipe test is that the app has lost its back-swipe.
    @MainActor
    static func swipeBackFromLeftEdge(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.6,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)),
                   withVelocity: .slow,
                   thenHoldForDuration: 0.4)
    }

    /// Identifier the app stamps on the task detail's header. Must match `TaskDetailHeader`.
    static let taskDetailHeaderIdentifier = "taskDetail.header"

    /// The task detail's header, whatever element type it happens to be.
    ///
    /// The suite asked for `app.staticTexts["Task Details"]` in five files. That could never
    /// match: the header is a BUTTON — tapping it scrolls the panel to the top — so the label
    /// is the button's. Nine tests reported "task detail did not appear" when it had, and the
    /// investigations that followed all went looking at the tap (task b86c97c5).
    ///
    /// Matched by identifier, not by label, so this keeps working when the app is in French.
    @MainActor
    static func taskDetailHeader(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: taskDetailHeaderIdentifier).firstMatch
    }

    /// Waits for the task detail to open. False means it did not.
    ///
    /// Ten seconds, not five. The push happens promptly on a warm simulator and not at all
    /// promptly on the fifth clone of a parallel run — and the cost of being wrong is
    /// asymmetric: too short skips the test with "task detail did not appear", which reads as
    /// the app being broken.
    @MainActor
    static func waitForTaskDetail(_ app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        taskDetailHeader(app).waitForExistence(timeout: timeout)
    }

    /// Identifier the app stamps on the comment box. Must match `CommentInput`.
    static let commentFieldIdentifier = "comment.field"

    /// The comment box, whatever element type it happens to be.
    ///
    /// The suite asked for `app.textFields` with a `placeholderValue` containing "comment",
    /// which could never match on two counts: the control is a `TextEditor`, which XCUITest
    /// exposes as a text VIEW, and its placeholder is a separate `Text` so `placeholderValue`
    /// is empty. Four tests skipped with "Comment input field not found" — a sentence about
    /// the app that was really about the query (task 91a7e180). Exactly the shape that once
    /// hid quick-add.
    @MainActor
    static func commentField(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: commentFieldIdentifier).firstMatch
    }

    /// Open the first task's detail and return its comment box, or fail saying which step broke.
    ///
    /// Four tests each rebuilt this out of `staticTexts CONTAINS 'Task'`, `tap()` and `sleep(1)`,
    /// which never checked that the detail had opened at all — so a failure one step earlier
    /// arrived labelled "comment field not found".
    @MainActor
    static func openFirstTaskComment(_ app: XCUIApplication,
                                     timeout: TimeInterval = 15) throws -> XCUIElement {
        guard let row = waitForFirstVisibleRow(app, timeout: timeout) else {
            throw UITestFailure("No task rows on screen — the seeder guarantees five")
        }
        tapCenter(row)
        guard waitForTaskDetail(app) else {
            throw UITestFailure("Task detail did not open")
        }
        let field = commentField(app)
        guard field.waitForExistence(timeout: timeout) else {
            throw UITestFailure("Comment box not found on an OPEN task detail — this one is the app")
        }
        return field
    }

    /// Identifier the app stamps on the quick-add field. Must match `QuickAddTaskView`.
    static let quickAddFieldIdentifier = "quickAdd.field"

    /// The quick-add field, whatever element type it happens to be.
    ///
    /// The suite used to ask for `app.textFields` with a `placeholderValue` containing "task",
    /// which could never match: the field is a `TextEditor`, which XCUITest exposes as a text
    /// VIEW, and its placeholder is a separate `Text` so `placeholderValue` is empty. Four tests
    /// reported "Quick add task field not found", which reads as the field being missing rather
    /// than the query being wrong.
    ///
    /// Matching on `descendants(matching: .any)` rather than a specific type means a future
    /// change from TextEditor to TextField does not silently break this again.
    @MainActor
    static func quickAddField(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: quickAddFieldIdentifier).firstMatch
    }

    /// Tap the quick-add field and wait until it can actually receive text.
    ///
    /// `tap()` returns as soon as the tap is delivered, not when focus has landed, so typing
    /// straight afterwards races the keyboard coming up. XCUITest reports that as
    /// "Neither element nor any descendant has keyboard focus", which reads like the field is
    /// wrong rather than early — and it only bites the first test in a class, while the app is
    /// still settling, so it looks like a flake rather than a missing wait.
    ///
    /// Returns false when focus never arrives, so callers can fail with a reason rather than
    /// obscurely on the next keystroke. Fail, not skip: a field that cannot take focus is a
    /// product bug (AITD-525).
    @MainActor
    @discardableResult
    static func focusQuickAdd(_ app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        let field = quickAddField(app)
        guard field.waitForExistence(timeout: timeout) else { return false }
        field.tap()
        return app.keyboards.element.waitForExistence(timeout: timeout)
    }

    /// Tap `text` out on the on-screen keyboard, a key at a time. False when a key is not there.
    ///
    /// Not `typeText`: iOS takes it for a hardware keyboard and can put the on-screen one away, and
    /// a web page then scrolls back as if there were none, which left the parity check's web field
    /// hidden under the keyboard when it came back (ADEV-1018).
    @MainActor
    static func tapKeys(_ text: String, in app: XCUIApplication) -> Bool {
        Thread.sleep(forTimeInterval: 1.0)  // keys tapped while the keyboard lands are dropped
        dismissKeyboardTip(app)
        for character in text {
            // The keys read upper case while shift is on, which the field decides.
            let names = character == " " ? ["space"]
                : [String(character), character.lowercased(), character.uppercased()]
            // A key is missing for a moment while the keyboard redraws in the other case (ADEV-1122).
            var key: XCUIElement?
            let deadline = Date().addingTimeInterval(3)
            repeat {
                key = names.map({ app.keyboards.keys[$0].firstMatch }).first(where: { $0.exists })
                if key == nil { dismissKeyboardTip(app) }
            } while key == nil && Date() < deadline
            guard let key else { return false }
            key.tap()
        }
        return true
    }

    /// A simulator's first keyboard shows a tip over its keys ("Speed up your typing by sliding your
    /// finger…"), once, and nothing can be typed until it is closed (ADEV-1122).
    @MainActor
    static func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Speed up your typing")).firstMatch
        let close = app.buttons["Continue"].firstMatch
        guard tip.exists, close.exists else { return }
        close.tap()
        Thread.sleep(forTimeInterval: 1.0)
    }

    /// Launch arguments for a test that needs the software keyboard drawn. A simulator can have
    /// `AutomaticMinimizationEnabled` stored as true in its com.apple.keyboard.preferences, and then
    /// draws none, with no `HardwareKeyboardLastSeen` for scripts/lib/sim-keyboard.sh to find
    /// (ADEV-1163, iPad Air 11", iOS 27.2). The arguments override it for this launch only.
    static let onScreenKeyboardArguments = ["-AutomaticMinimizationEnabled", "NO"]

    /// Where the on-screen keyboard is, or nil when none is drawn.
    ///
    /// A Keyboard element is not proof of one: minimised for a hardware keyboard, it is full width
    /// with no height at the window's bottom edge, which reads as docked by its width, and pinching
    /// it throws "point.x != INFINITY" (ADEV-1163).
    @MainActor
    static func onScreenKeyboardFrame(_ app: XCUIApplication) -> CGRect? {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return nil }
        let frame = keyboard.frame
        guard !frame.isNull, !frame.isInfinite, frame.width > 1, frame.height > 1,
              frame.minY < app.windows.firstMatch.frame.maxY - 1 else { return nil }
        return frame
    }

    /// The full-width keyboard, spread back out of an iPad's small floating one, which a simulator
    /// can start with and remembers. False when it would not dock, or none is on screen.
    @MainActor
    static func dockKeyboard(_ app: XCUIApplication) -> Bool {
        pinchKeyboard(app, floating: false)
    }

    /// An iPad's small floating keyboard, pinched in from the docked one as on a real iPad. False
    /// when it would not float, or none is on screen.
    @MainActor
    static func floatKeyboard(_ app: XCUIApplication) -> Bool {
        pinchKeyboard(app, floating: true)
    }

    /// The simulator misses a pinch now and then (measured: one run in two), so a few tries. Only a
    /// keyboard that is on screen is pinched.
    @MainActor
    private static func pinchKeyboard(_ app: XCUIApplication, floating: Bool) -> Bool {
        let width = app.windows.firstMatch.frame.width
        func isThere() -> Bool {
            guard let frame = onScreenKeyboardFrame(app) else { return false }
            return (frame.width < width - 1) == floating
        }
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 1)
            if isThere() { return true }
            dismissKeyboardTip(app)
            guard onScreenKeyboardFrame(app) != nil else { continue }
            app.keyboards.firstMatch.pinch(withScale: floating ? 0.3 : 3, velocity: floating ? -2 : 2)
        }
        Thread.sleep(forTimeInterval: 1)
        return isThere()
    }

    /// An app on the stand-in project's board with no account, and the move-to-Waiting prompt open on
    /// its "Waiting on…" side: Project task 1, moved to Waiting from its card's quick changer
    /// (ADEV-1449, ADEV-1446).
    @MainActor
    static func openWaitingPrompt(_ orientation: UIDeviceOrientation) throws -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = makeApp(offline: true)
        app.launchArguments += [projectBoardArgument, projectTasksArgument, "board"] + onScreenKeyboardArguments
        app.launch()
        let local = app.buttons[useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        let title = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                         taskRowIdentifier, "Project task 1")).firstMatch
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
        let control = app.buttons.matching(identifier: taskRowIdentifier).allElementsBoundByIndex
            .first { abs($0.frame.midY - title.frame.midY) < 30 && $0.frame.maxX <= title.frame.minX }
        tapCenter(try XCTUnwrap(control, "the card has no leading control beside its title"))
        let waiting = app.buttons["projectState.waiting"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 5), "the quick changer has no Waiting")
        waiting.tap()
        let mode = app.segmentedControls["waiting.prompt.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 10), "the prompt did not open")
        mode.buttons.element(boundBy: 1).tap()
        return app
    }

    /// Put the keyboard away the way a person can: Return in an empty quick add drops its focus
    /// (`QuickAddTaskView`). Swiping does not — and on the way back from a task, quick add takes
    /// focus again and the keyboard rises over the bottom of the list, where a task created a
    /// moment ago sits, so no swipe ever brought it clear (AITD-543).
    @MainActor
    static func putQuickAddKeyboardAway(_ app: XCUIApplication) {
        let field = quickAddField(app)
        guard app.keyboards.count > 0, field.exists, (field.value as? String ?? "").isEmpty else { return }
        field.typeText("\n")
        let gone = NSPredicate(format: "count == 0")
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: app.keyboards)], timeout: 3)
    }

    /// The first row on the current screen, or nil when nothing is on screen yet.
    @MainActor
    static func firstVisibleRow(_ app: XCUIApplication) -> XCUIElement? {
        visibleRows(app).first
    }

    /// Waits for a row to appear, then returns it. Nil means the screen never populated —
    /// callers fail on that, since the seeder guarantees five fixture tasks (AITD-525).
    ///
    /// The wait is for a REAL task row. `visibleRows` falls back to `app.cells` for screens
    /// that have none, and the sidebar's cells are in the tree from the first frame — so a
    /// wait built on it returned instantly, every time, with a sidebar cell. The caller then
    /// tapped that and skipped with "task detail did not appear", which is true and says
    /// nothing (task b86c97c5). The fallback still happens, but only once the deadline has
    /// passed and there is nothing better to offer.
    @MainActor
    static func waitForFirstVisibleRow(_ app: XCUIApplication,
                                       timeout: TimeInterval = 15) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let identified = app.cells
                .containing(.any, identifier: taskRowIdentifier)
                .allElementsBoundByIndex
            if let row = identified.first { return row }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return firstVisibleRow(app)
    }

    /// The static text naming a task just created, scrolled into view if it landed off screen.
    ///
    /// Quick add keeps the keyboard up, which clips the list to the space above it — four rows
    /// on an iPhone 17 — and a new task sorts below the fixtures, out of the lazy accessibility
    /// tree. "My Tasks, 6" counted it while `waitForExistence` reported it missing, so every
    /// creation test failed on a task that had been created (AITD-525).
    ///
    /// The scroll has to be the LIST's. This used to `app.swipeDown()` to put the keyboard away
    /// and then `app.swipeUp()`, and neither did anything: the keyboard stayed up and the list
    /// stayed at 0% through all four swipes, while one `swipeUp()` on the list's collection view
    /// took it to 100%. The row the app had drawn sat just out of reach, and five tests went red
    /// on a list that was right (AITD-543). A row counts only once it is inside the list's
    /// visible frame and clear of the keyboard, so a caller never taps a key thinking it tapped
    /// the row.
    @MainActor
    static func waitForCreatedTask(_ app: XCUIApplication, titled title: String,
                                   timeout: TimeInterval = 5) -> XCUIElement? {
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        let list = app.collectionViews.containing(.any, identifier: taskRowIdentifier).firstMatch
        func onScreen() -> Bool {
            guard text.exists else { return false }
            let frame = text.frame
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            // Quick add takes focus again on the way back from a task, and the keyboard rises
            // over the list before the list shrinks for it: a tap there typed an "R" into quick
            // add instead of opening the task (AITD-543).
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists, keyboard.frame.contains(centre) { return false }
            guard list.exists else { return true }
            return list.frame.contains(centre)
        }
        if text.waitForExistence(timeout: timeout), onScreen() { return text }
        putQuickAddKeyboardAway(app)
        if onScreen() { return text }
        // Down the list first, where a new task sorts; then back up, for a row scrolled past.
        let surface = list.exists ? list : app
        for down in [true, true, true, true, false, false, false, false] {
            if down { surface.swipeUp() } else { surface.swipeDown() }
            if text.waitForExistence(timeout: 2), onScreen() { return text }
        }
        return nil
    }
}
