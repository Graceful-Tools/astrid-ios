//  WebParityCaptureUITests.swift
//  The native app and the web, the same screen at the same size (ADEV-1018). `npm run parity:check`.
//
//  Every client should match the iOS experience. This captures each screen twice on one simulator,
//  signed in as one per-run account with one set of seeded data: once in the native app, once as
//  the web app in the app's Debug-only web view (`WebKeyboardCheck`, full bleed, so the page fills
//  the screen the way the app does). Each capture is attached as `parity-<screen>-app` or
//  `parity-<screen>-web`; `scripts/parity-check.sh` exports them and `scripts/parity-compose.swift`
//  puts each pair side by side with a difference image and a score. Screens: list, task details,
//  project board, settings, the open sidebar, quick add with the keyboard up, the sheet behind
//  quick add's checkbox, the details' assignee, due, time, repeat and list pickers, a list with
//  no tasks, My Tasks, and an iPad on its side with its sidebar hidden (`--screens` picks some).
//  Three interactions are filmed instead: opening a task, opening the sidebar, swiping a row.
//
//  Nothing here asserts that the two look alike: a difference is a finding to look at, not a test
//  failure. A test fails only when it could not reach the screen it was asked to capture.
//
//  Skips in every run but the parity check's: it needs a live web server, and the session plist
//  carries `parityCheck` only when `scripts/parity-check.sh` wrote it.

import XCTest

final class WebParityCaptureUITests: XCTestCase {

    /// Must match `WebKeyboardCheck.urlArgument`.
    static let urlArgument = "-keyboardCheckURL"
    /// Must match `WebKeyboardCheck.fullBleedArgument`.
    static let fullBleedArgument = "-keyboardCheckFullBleed"
    /// Must match `WebKeyboardCheck.themeArgument`.
    static let themeArgument = "-keyboardCheckTheme"
    /// The native app's theme setting, `@AppStorage("themeMode")` (`ThemeMode`).
    static let nativeThemeArgument = "-themeMode"
    /// Must match `WebKeyboardCheck.urlIdentifier`.
    static let urlIdentifier = "keyboardCheck.url"
    /// Must match `WebKeyboardCheck.watchArgument`.
    static let watchArgument = "-keyboardCheckWatch"
    /// Must match `WebKeyboardCheck.watchIdentifier`.
    static let watchIdentifier = "keyboardCheck.watch"
    /// Must match `WebKeyboardCheck.errorsIdentifier`.
    static let errorsIdentifier = "keyboardCheck.errors"
    /// Must match `WebKeyboardCheck.viewportIdentifier`.
    static let viewportIdentifier = "keyboardCheck.viewport"
    /// Must match `Brand.urlScheme` for the stock app.
    static let urlScheme = "astrid"

    /// What both clients say on a private list with no tasks (`empty.personal`, en.json
    /// `emptyState.personal`).
    static let emptyListWords = "Ready to capture your thoughts? Tap add a task to create your first task!"

    /// Long enough for images, avatars and the web's fonts to land, so a capture is the screen at
    /// rest rather than mid-load.
    private let settle: TimeInterval = 2.5

    private var fixtures: UITestFixtures!

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard UITestSessionResource.parityCheck else {
            throw XCTSkip("Only under `npm run parity:check`, which needs a live web server (ADEV-1018).")
        }
        guard let fixtures = UITestLaunch.fixtures else {
            throw UITestFailure("The parity check minted no fixture ids — it needs a per-run account.")
        }
        self.fixtures = fixtures
    }

    override func tearDown() {
        // The simulator keeps its orientation after the run; leave it as the other UI tests expect.
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    // MARK: - Variants

    /// The variant of the screen being captured; `openNative` and `openWeb` launch in its theme.
    private var variant = ParityVariant.standard

    /// Run `body` once per variant, the device turned to it first. A variant that cannot reach
    /// its screen is recorded and the next one still runs.
    @MainActor
    private func eachVariant(_ body: (ParityVariant) throws -> Void) {
        for variant in ParityVariant.requested {
            self.variant = variant
            XCUIDevice.shared.orientation = variant.landscape ? .landscapeLeft : .portrait
            do {
                try body(variant)
            } catch {
                XCTFail("\(variant.screen("variant")): \(error)")
            }
        }
    }

    // MARK: - Screens

    @MainActor
    func testADEV1018_list() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("list")
            let native = try openNative(list: list.id)
            guard native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            settleSidebar(native)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// A list with no tasks: Astrid and what she says about it.
    @MainActor
    func testADEV1018_emptyList() throws {
        guard let list = fixtures.lists.empty else {
            throw UITestFailure("The run seeded no empty list (lists.empty fixture)")
        }

        eachVariant { variant in
            let screen = variant.screen("empty")
            let native = try openNative(list: list.id)
            guard native.staticTexts[Self.emptyListWords].firstMatch.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's empty list never said \"\(Self.emptyListWords)\"")
            }
            settleSidebar(native)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: Self.emptyListWords)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    @MainActor
    func testADEV1018_taskDetails() throws {
        let task = try openTask()

        eachVariant { variant in
            let screen = variant.screen("details")
            let native = try openNativeDetails(of: task, screen)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWebDetails(of: task, screen)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// Who can take the task, opened from its details. Nobody is picked, so nothing is saved.
    @MainActor
    func testADEV1018_assigneePicker() throws {
        let task = try openTask()

        eachVariant { variant in
            let screen = variant.screen("assignee")
            let native = try openNativeDetails(of: task, screen)
            // The row shows the assignee's name, which changes with the run; its × has a name of its own.
            let clear = native.buttons["assignee-clear"].firstMatch
            guard waitUntilHittable(clear) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's task details show no assignee")
            }
            tapLeft(of: clear, in: native)
            // Only the open picker says it (`assignee.someone_else`).
            guard native.staticTexts["Someone else"].firstMatch.waitForExistence(timeout: 10) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's assignee picker never opened")
            }
            // It opens on cached agents, then asks the server who can be assigned (as in quick add).
            Thread.sleep(forTimeInterval: 4)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWebDetails(of: task, screen)
            // en.json `assignee.clear`.
            let webClear = web.webViews.buttons["Unassign"].firstMatch
            guard waitUntilHittable(webClear) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's task details show no assignee")
            }
            tapLeft(of: webClear, in: web)
            // Its first choice (en.json `tasks.unassigned`); the task has someone, so nothing else says it.
            let unassigned = web.webViews.staticTexts["Unassigned"].firstMatch
            guard unassigned.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's assignee picker never opened")
            }
            Thread.sleep(forTimeInterval: 4)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The due date's quick picks and calendar, opened from the task's details. No date is picked.
    @MainActor
    func testADEV1018_duePicker() throws {
        let task = try openTask()

        eachVariant { variant in
            let screen = variant.screen("due")
            let native = try openNativeDetails(of: task, screen)
            let trigger = native.buttons["datePicker.trigger"].firstMatch
            // On the iPhone it never reads as hittable, though it is in plain sight and a tap opens it.
            guard trigger.waitForExistence(timeout: 10) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's task details show no due date")
            }
            UITestLaunch.tapCenter(trigger)
            guard waitUntilHittable(native.buttons["sheet.close"].firstMatch) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's due date picker never opened")
            }
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWebDetails(of: task, screen)
            // en.json `time.noDate`: the seeded task has none. "No date" until web ADEV-1181.
            let noDate = web.webViews.staticTexts["No due date"].firstMatch
            guard waitUntilHittable(noDate) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's task details show no due date")
            }
            UITestLaunch.tapCenter(noDate)
            // The picker's second quick pick (en.json `time.tomorrow`).
            guard web.webViews.buttons["Tomorrow"].firstMatch.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's due date picker never opened")
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The time picker of a task due at a time. No time is picked.
    @MainActor
    func testADEV1018_timePicker() throws {
        let task = try namedTask("dueToday")
        // The web's words for it, "9am" or "9:30am" (`formatConciseClockTime`), in this device's zone.
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let text = task.dueDateTime, let due = parser.date(from: text) else {
            throw UITestFailure("The dueToday fixture has no readable time (\(task.dueDateTime ?? "none"))")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = Calendar.current.component(.minute, from: due) == 0 ? "ha" : "h:mma"
        let webTime = formatter.string(from: due).lowercased()

        eachVariant { variant in
            let screen = variant.screen("time")
            try captureNativePicker(of: task, screen, trigger: "timePicker.trigger")

            let web = try openWebDetails(of: task, screen)
            let chip = web.webViews.staticTexts.matching(NSPredicate(format: "label == %@", webTime))
            try tapInWebDetails(chip, in: web, screen, "time \"\(webTime)\"")
            // The chip becomes a button that opens the picker (`TimePicker`); a finger taps twice.
            // WebKit reports a button that opens a dialog as neither a button nor a text.
            let button = web.webViews.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ AND elementType != %d", webTime,
                            XCUIElement.ElementType.staticText.rawValue))
            guard button.firstMatch.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's time never became a button")
            }
            try tapInWebDetails(button, in: web, screen, "time button")
            // en.json `time.setTime`.
            guard web.webViews.buttons["Set Time"].firstMatch.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's time picker never opened")
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The repeat choices of a task that repeats daily. None is picked.
    @MainActor
    func testADEV1018_repeatPicker() throws {
        let task = try namedTask("dailyRepeating")

        eachVariant { variant in
            let screen = variant.screen("repeat")
            try captureNativePicker(of: task, screen, trigger: "repeatPicker.trigger")

            let web = try openWebDetails(of: task, screen)
            // "Daily (from due date)" (en.json `repeating.daily`, `summary.labelFromDueDate`).
            let chip = web.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Daily"))
            try tapInWebDetails(chip, in: web, screen, "repeat")
            // Only the open menu says it (en.json `repeating.yearly`).
            let yearly = web.webViews.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Yearly")).firstMatch
            guard yearly.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's repeat choices never opened")
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The lists a task is on, open for editing in its details. No list is added or removed.
    @MainActor
    func testADEV1018_listsPicker() throws {
        let task = try openTask()
        let name = fixtures.lists.main.name
        // Both sides' search field says it (en.json `tasks.detail.searchLists`).
        let search = NSPredicate(format: "placeholderValue == %@", "Search lists...")

        eachVariant { variant in
            let screen = variant.screen("lists")
            let native = try openNativeDetails(of: task, screen)
            // The row is one button named after its lists; the sidebar's row and the task rows have
            // identifiers. On the iPhone it never reads as hittable, like the due date (`due`).
            let row = native.buttons.matching(
                NSPredicate(format: "label CONTAINS %@ AND identifier == ''", name))
            guard row.firstMatch.waitForExistence(timeout: 10), let shown = row.allElementsBoundByIndex.last else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's task details show no lists")
            }
            UITestLaunch.tapCenter(shown)
            guard native.textFields.matching(search).firstMatch.waitForExistence(timeout: 10) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list picker never opened")
            }
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWebDetails(of: task, screen)
            let chip = web.webViews.staticTexts.matching(NSPredicate(format: "label == %@", name))
            try tapInWebDetails(chip, in: web, screen, "lists")
            guard web.webViews.textFields.matching(search).firstMatch.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's list picker never opened")
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The run's seeded project board, opened on its Inbox column. A phone shows one column at a
    /// time and both clients open on Inbox, so the pair compares the same column.
    @MainActor
    func testADEV1018_projectBoard() throws {
        guard let board = fixtures.lists.board, let card = fixtures.tasks["boardInbox"] else {
            throw UITestFailure("The run seeded no project board (lists.board / boardInbox fixtures)")
        }

        eachVariant { variant in
            let screen = variant.screen("board")
            let native = try openNative(list: board.id)
            let title = native.staticTexts.matching(NSPredicate(format: "label == %@", card.title)).firstMatch
            guard title.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's board never showed its Inbox card \"\(card.title)\"")
            }
            settleSidebar(native)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(board.id)", waitingFor: card.title)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// Settings' first page: the app's from the sidebar's gear, the web's hub at `/settings`.
    @MainActor
    func testADEV1018_settings() throws {
        eachVariant { variant in
            let screen = variant.screen("settings")
            let native = try openNativeSidebar()
            let gear = native.buttons["sidebar.settings"].firstMatch
            guard waitUntilHittable(gear) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's sidebar never showed its Settings button")
            }
            UITestLaunch.tapCenter(gear)
            let profile = native.descendants(matching: .any).matching(identifier: "settings.profile").firstMatch
            guard waitUntilHittable(profile) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's Settings never opened")
            }
            settleSidebar(native)
            capture(native, "\(screen)-app")
            native.terminate()

            // The hub's first card (en.json `settingsPages.accountAccess.title`).
            let web = try openWeb("/settings", waitingFor: "Account & Access")
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The sidebar open beside or over the run's list: opened with the menu button where a device
    /// hides it, already showing where it does not.
    @MainActor
    func testADEV1018_sidebar() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("sidebar")
            // On the list first, so both sides highlight the same row.
            let native = try openNative(list: list.id)
            guard native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            settleSidebar(native)
            showSidebar(native)
            guard waitUntilHittable(native.buttons["sidebar.settings"].firstMatch) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's sidebar never opened")
            }
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            guard waitForWebSidebarOrMenu(web) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web shows neither its sidebar nor a menu button (\(watchLine(web)))")
            }
            if !webSidebarIsShowing(web) { UITestLaunch.tapCenter(webMenuButton(web)) }
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, !webSidebarIsShowing(web) { Thread.sleep(forTimeInterval: 0.25) }
            guard webSidebarIsShowing(web) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's sidebar never opened")
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// My Tasks: what is assigned to the run's person, whatever list it is on.
    @MainActor
    func testADEV1018_myTasks() throws {
        let task = try openTask()

        eachVariant { variant in
            let screen = variant.screen("mytasks")
            let native = try openNativeSidebar()
            let row = native.descendants(matching: .any).matching(identifier: "sidebar.myTasks").firstMatch
            guard waitUntilHittable(row) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's sidebar never showed My Tasks")
            }
            row.tap()
            settleSidebar(native)
            // The page's own title, so a list left open from another screen cannot pass for it.
            let title = native.descendants(matching: .any)
                .matching(identifier: UITestLaunch.taskListTitleIdentifier).firstMatch
            guard native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 20),
                  title.exists, title.label.contains("My Tasks") else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's My Tasks never showed \"\(task.title)\" (title: \(title.exists ? title.label : "none"))")
            }
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/", waitingFor: task.title)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The run's list with the sidebar beside it hidden. Only an iPad on its side keeps one beside
    /// the list; anywhere else it is a drawer, closed in `list`. Both sides are put back after.
    @MainActor
    func testADEV1018_collapsedSidebar() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            guard variant.landscape else { return }
            let screen = variant.screen("collapsed")
            // Its sidebar is open: `openNative` opens it to choose the list.
            let native = try openNative(list: list.id)
            guard native.staticTexts[task.title].firstMatch.waitForExistence(timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            let menu = native.buttons["taskList.menu"].firstMatch
            UITestLaunch.tapCenter(menu)
            settleSidebar(native)
            guard contentIsShowing(native) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's sidebar never closed")
            }
            capture(native, "\(screen)-app")
            // The app remembers a hidden sidebar (`iPadSidebarHidden`); leave it as it was.
            showSidebar(native)
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            // en.json `navigation.hideSidebar`, `navigation.showSidebar`.
            let hide = web.webViews.buttons["Hide sidebar"].firstMatch
            guard waitUntilHittable(hide, timeout: 15) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's sidebar has no button to hide it (\(watchLine(web)))")
            }
            UITestLaunch.tapCenter(hide)
            guard waitUntilHittable(web.webViews.buttons["Show sidebar"].firstMatch), !webSidebarIsShowing(web) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's sidebar never closed (\(watchLine(web)))")
            }
            // Its page data is gone with the web view, so nothing to put back.
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// Quick add on the run's list, the same words typed and the on-screen keyboard up. Nothing is
    /// submitted, so both sides show the same list.
    @MainActor
    func testADEV1018_quickAdd() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("quickadd")
            let native = try openNativeQuickAdd(on: list.id, showing: task.title, screen)
            guard UITestLaunch.focusQuickAdd(native), type(quickAddDraft, in: native, showing: {
                (UITestLaunch.quickAddField(native).value as? String) == self.quickAddDraft
            }) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's quick add never held \"\(quickAddDraft)\" with the keyboard up")
            }
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            UITestLaunch.tapCenter(try webQuickAdd(web, screen).field)
            let line = web.staticTexts[Self.viewportIdentifier].firstMatch
            guard web.keyboards.firstMatch.waitForExistence(timeout: 10),
                  type(quickAddDraft, in: web, showing: { line.exists && line.label.contains(self.quickAddDraft) }) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's quick add never held \"\(quickAddDraft)\" with the keyboard up (\(line.exists ? line.label : "no viewport line"))")
            }
            // Where the page says the field is, for whoever reads the pair.
            let verdict = XCTAttachment(string: line.label)
            verdict.name = "\(screen) web field"
            verdict.lifetime = .keepAlways
            add(verdict)
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    /// The sheet behind quick add's checkbox: who, priority and date for the next task.
    @MainActor
    func testADEV1018_quickAddOptions() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("options")
            let native = try openNativeQuickAdd(on: list.id, showing: task.title, screen)
            // The 34 pt checkbox to the field's left has no name of its own (`QuickAddTaskView`).
            let field = UITestLaunch.quickAddField(native).frame
            native.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: field.minX - 12 - 17, dy: field.midY)).tap()
            guard waitUntilHittable(native.staticTexts["Unassigned"].firstMatch) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's quick add options never opened")
            }
            // The sheet opens on cached agents, then asks the server who can be assigned. Nothing on
            // screen says the answer is in, and it may be nobody, so give it a moment.
            Thread.sleep(forTimeInterval: 4)
            capture(native, "\(screen)-app")
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            UITestLaunch.tapCenter(try webQuickAdd(web, screen).options)
            // Only this sheet says it on this page. The row lost its second line, "No one assigned",
            // on 2026-12-22 (web ADEV-1127).
            let unassigned = web.webViews.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "Unassigned")).firstMatch
            guard unassigned.waitForExistence(timeout: 10) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web's quick add options never opened")
            }
            capture(web, "\(screen)-web")
            web.terminate()
        }
    }

    // MARK: - Interactions

    // `scripts/parity-check.sh` films the simulator while these run, and `scripts/parity-motion.swift`
    // cuts the frames around each `motion-<screen>-<side>` mark. The script runs them in ocean, upright.

    /// Tap a task: its details open.
    @MainActor
    func testADEV1018_openDetailsMotion() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("opendetails")
            let native = try openNative(list: list.id)
            guard let row = UITestLaunch.waitForCreatedTask(native, titled: task.title, timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            settleSidebar(native)
            try film("\(screen)-app", native, { UITestLaunch.tapCenter(row) }, reached: {
                UITestLaunch.waitForTaskDetail(native, timeout: 10)
            })
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            let title = web.webViews.staticTexts[task.title].firstMatch
            try film("\(screen)-web", web, { UITestLaunch.tapCenter(title) }, reached: {
                self.commentComposer(web).waitForExistence(timeout: 10)
            })
            web.terminate()
        }
    }

    /// ADEV-1216, measuring only: each side opened three times, and on web a second open on the same
    /// page, filmed, with the app's log of every step (`TapTiming`).
    @MainActor
    func testADEV1216_tapTiming() throws {
        let open = fixtures.tasks.classic.filter { $0.completed != true }
        guard open.count > 1 else { throw UITestFailure("The run seeded fewer than two open tasks") }
        let list = fixtures.lists.main

        for run in 1...3 {
            tapLog = "/tmp/astrid-tap-\(UUID().uuidString).jsonl"
            let native = try openNative(list: list.id)
            guard let row = UITestLaunch.waitForCreatedTask(native, titled: open[0].title, timeout: 20) else {
                throw UITestFailure("The app's list never showed \"\(open[0].title)\"")
            }
            settleSidebar(native)
            try film("tap\(run)first-app", native, { UITestLaunch.tapCenter(row) }, reached: {
                UITestLaunch.waitForTaskDetail(native, timeout: 10)
            })
            native.terminate()
            attachTapLog("taplog-\(run)-app")

            tapLog = "/tmp/astrid-tap-\(UUID().uuidString).jsonl"
            let web = try openWeb("/lists/\(list.id)", waitingFor: open[0].title)
            let first = web.webViews.staticTexts[open[0].title].firstMatch
            let firstFrame = first.frame
            try film("tap\(run)first-web", web, { UITestLaunch.tapCenter(first) }, reached: {
                self.commentComposer(web).waitForExistence(timeout: 10)
            })
            // The phone goes back; the iPad closes its pane when the open row is tapped again.
            let back = web.webViews.buttons["Back to list"].firstMatch
            if back.exists, back.isHittable {
                UITestLaunch.tapCenter(back)
            } else {
                web.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: firstFrame.midX, dy: firstFrame.midY)).tap()
            }
            Thread.sleep(forTimeInterval: 7)  // past the marker's own clearing
            let second = web.webViews.staticTexts[open[1].title].firstMatch
            try film("tap\(run)second-web", web, { UITestLaunch.tapCenter(second) }, reached: {
                self.commentComposer(web).waitForExistence(timeout: 10)
            })
            web.terminate()
            attachTapLog("taplog-\(run)-web")
        }
    }

    /// Fresh web opens, the recorder off and on in turn: what the recorder itself does to the times.
    @MainActor
    func testADEV1216_control() throws {
        let task = try openTask()
        for run in 1...3 {
            for recorded in [false, true] {
                tapLog = recorded ? "/tmp/astrid-tap-\(UUID().uuidString).jsonl" : nil
                let web = try openWeb("/lists/\(fixtures.lists.main.id)", waitingFor: task.title)
                let row = web.webViews.staticTexts[task.title].firstMatch
                try film("tap\(run)\(recorded ? "recorded" : "control")-web", web, { UITestLaunch.tapCenter(row) }, reached: {
                    self.commentComposer(web).waitForExistence(timeout: 10)
                })
                web.terminate()
                if recorded { attachTapLog("taplog-\(run)-recorded") }
            }
        }
    }

    private var tapLog: String?

    @MainActor
    private func attachTapLog(_ name: String) {
        guard let tapLog, let text = try? String(contentsOfFile: tapLog, encoding: .utf8) else {
            return XCTFail("\(name): the app wrote no tap log")
        }
        let log = XCTAttachment(string: text)
        log.name = name
        log.lifetime = .keepAlways
        add(log)
        try? FileManager.default.removeItem(atPath: tapLog)
    }

    /// Tap the menu button: the sidebar slides in over the list.
    @MainActor
    func testADEV1018_openSidebarMotion() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("opensidebar")
            let native = try openNative(list: list.id)
            settleSidebar(native)
            guard contentIsShowing(native) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's sidebar never closed, so there is none to open")
            }
            let menu = native.buttons.matching(identifier: "taskList.menu").firstMatch
            try film("\(screen)-app", native, { UITestLaunch.tapCenter(menu) }, reached: {
                self.waitUntilHittable(native.buttons["sidebar.settings"].firstMatch)
            })
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            guard waitUntilHittable(webMenuButton(web), timeout: 15), !webSidebarIsShowing(web) else {
                capture(web, "\(screen)-web-unreached")
                throw UITestFailure("The web shows no menu button to open its sidebar (\(watchLine(web)))")
            }
            let webMenu = webMenuButton(web)
            try film("\(screen)-web", web, { UITestLaunch.tapCenter(webMenu) }, reached: { self.webSidebarIsShowing(web) })
            web.terminate()
        }
    }

    /// Drag a task row left and let go: it rests open on Delete, and the task stays. The web deletes
    /// at 80 pt or 200 pt/s (core `gesture.swipe-commit-*`), so it gets a short drag. iOS springs one
    /// that short shut, and deletes only past half the row, so the app gets a longer one.
    @MainActor
    func testADEV1018_swipeRowMotion() throws {
        let task = try openTask()
        let list = fixtures.lists.main

        eachVariant { variant in
            let screen = variant.screen("swiperow")
            let native = try openNative(list: list.id)
            guard let row = UITestLaunch.waitForCreatedTask(native, titled: task.title, timeout: 20) else {
                capture(native, "\(screen)-app-unreached")
                throw UITestFailure("The app's list never showed \"\(task.title)\"")
            }
            settleSidebar(native)
            let title = row.frame
            try film("\(screen)-app", native, { self.dragLeft(native, from: title, by: 110) }, reached: {
                native.buttons["Delete"].firstMatch.waitForExistence(timeout: 5)
            })
            native.terminate()

            let web = try openWeb("/lists/\(list.id)", waitingFor: task.title)
            let webTitle = web.webViews.staticTexts[task.title].firstMatch.frame
            try film("\(screen)-web", web, { self.dragLeft(web, from: webTitle, by: 60) }, reached: {
                // en.json `actions.delete`.
                web.webViews.buttons["Delete"].firstMatch.waitForExistence(timeout: 5)
            })
            web.terminate()
        }
    }

    /// How long a filmed screen is left alone after the gesture. Longer than `tail` in
    /// `scripts/parity-motion.swift`, which looks that far.
    private static let playOut: TimeInterval = 4

    /// Do `gesture` on a screen at rest, leave it alone while it plays out, and mark its two ends.
    @MainActor
    private func film(_ name: String, _ app: XCUIApplication, _ gesture: () -> Void, reached: () -> Bool) throws {
        Thread.sleep(forTimeInterval: settle)
        let began = Date().timeIntervalSince1970
        gesture()
        let ended = Date().timeIntervalSince1970
        // Asking the app what is on screen makes it stutter, so not until the movement is over.
        Thread.sleep(forTimeInterval: Self.playOut)
        guard reached() else {
            capture(app, "\(name)-unreached")
            throw UITestFailure("\(name): the gesture did not do what it should")
        }
        let mark = XCTAttachment(string: String(format: "%.3f %.3f", began, ended))
        mark.name = "motion-\(name)"
        mark.lifetime = .keepAlways
        add(mark)
    }

    @MainActor
    private func dragLeft(_ app: XCUIApplication, from title: CGRect, by distance: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: title.midX, dy: title.midY)).press(
            forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: title.midX - distance, dy: title.midY)),
            withVelocity: XCUIGestureVelocity(80), thenHoldForDuration: 0.1)
    }

    // MARK: - Steps

    /// The native app with `task`'s details open, reached from the run's list.
    @MainActor
    private func openNativeDetails(of task: UITestFixtures.TaskRef, _ screen: String) throws -> XCUIApplication {
        let app = try openNative(list: fixtures.lists.main.id)
        guard let row = UITestLaunch.waitForCreatedTask(app, titled: task.title, timeout: 20) else {
            capture(app, "\(screen)-app-unreached")
            throw UITestFailure("The app's list never showed \"\(task.title)\"")
        }
        UITestLaunch.tapCenter(row)
        guard UITestLaunch.waitForTaskDetail(app, timeout: 20) else {
            capture(app, "\(screen)-app-unreached")
            throw UITestFailure("The app's task details for \"\(task.title)\" never opened")
        }
        return app
    }

    /// The web with `task`'s details open.
    @MainActor
    private func openWebDetails(of task: UITestFixtures.TaskRef, _ screen: String) throws -> XCUIApplication {
        let app = try openWeb("/lists/\(fixtures.lists.main.id)?task=\(task.id)", waitingFor: task.title)
        if !commentComposer(app).waitForExistence(timeout: 6) {
            // The phone highlights the row rather than opening it from the URL; tap it as a finger would.
            UITestLaunch.tapCenter(app.webViews.staticTexts[task.title].firstMatch)
            guard commentComposer(app).waitForExistence(timeout: 10) else {
                capture(app, "\(screen)-web-unreached")
                throw UITestFailure("The web's task details for \"\(task.title)\" never opened")
            }
        }
        return app
    }

    /// Open the picker sheet behind a chip of the app's When row, and capture it.
    @MainActor
    private func captureNativePicker(of task: UITestFixtures.TaskRef, _ screen: String, trigger: String) throws {
        let app = try openNativeDetails(of: task, screen)
        // Existence, not hittability: on the iPhone the When row never reads as hittable (`due`).
        let chip = app.buttons[trigger].firstMatch
        guard chip.waitForExistence(timeout: 10) else {
            capture(app, "\(screen)-app-unreached")
            throw UITestFailure("The app's task details have no \(trigger)")
        }
        UITestLaunch.tapCenter(chip)
        guard waitUntilHittable(app.buttons["sheet.close"].firstMatch) else {
            capture(app, "\(screen)-app-unreached")
            throw UITestFailure("The app's \(trigger) opened no picker")
        }
        capture(app, "\(screen)-app")
        app.terminate()
    }

    /// The rightmost match on screen. The open details stand right of the sidebar and the list, or
    /// cover them on a phone, so a word all three say is the details' own when it is furthest right.
    /// Not the last in the page: an iPad on its side lists the details before the list's title, and
    /// the tap opened the title for editing instead (web ADEV-1187).
    @MainActor
    private func rightmostHittable(_ matches: XCUIElementQuery) -> XCUIElement? {
        matches.allElementsBoundByIndex.filter { $0.isHittable }.max { $0.frame.minX < $1.frame.minX }
    }

    /// Tap the open details' own copy of `matches`.
    @MainActor
    private func tapInWebDetails(_ matches: XCUIElementQuery, in app: XCUIApplication,
                                 _ screen: String, _ what: String) throws {
        guard matches.firstMatch.waitForExistence(timeout: 10), let shown = rightmostHittable(matches) else {
            capture(app, "\(screen)-web-unreached")
            throw UITestFailure("The web's task details show no \(what)")
        }
        // Where it tapped and what else matched, for when the tap opens something else.
        let frames = matches.allElementsBoundByIndex.map { "\($0.frame)" }
        let log = XCTAttachment(string: "tapped \(shown.frame) of \(frames.joined(separator: ", "))")
        log.name = "\(screen) web tap on \(what)"
        log.lifetime = .keepAlways
        add(log)
        UITestLaunch.tapCenter(shown)
    }

    /// Tap the field a × clears: the assignee's name, just left of its button on both sides.
    @MainActor
    private func tapLeft(of clear: XCUIElement, in app: XCUIApplication) {
        let frame = clear.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX - 60, dy: frame.midY)).tap()
    }

    /// Letters and spaces only: `#`, `@` and `!` open pickers.
    private let quickAddDraft = "Buy oat milk"

    /// The native app on list `listId`, its sidebar closed and its quick add in reach.
    @MainActor
    private func openNativeQuickAdd(on listId: String, showing title: String,
                                    _ screen: String) throws -> XCUIApplication {
        let app = try openNative(list: listId)
        guard app.staticTexts[title].firstMatch.waitForExistence(timeout: 20) else {
            capture(app, "\(screen)-app-unreached")
            throw UITestFailure("The app's list never showed \"\(title)\"")
        }
        settleSidebar(app)
        guard waitUntilHittable(UITestLaunch.quickAddField(app)) else {
            capture(app, "\(screen)-app-unreached")
            throw UITestFailure("The app's list shows no quick add")
        }
        return app
    }

    /// The web list's quick add: its field, and the checkbox that opens its options
    /// (en.json `tasks.selectPriorityOrAssignee`).
    @MainActor
    private func webQuickAdd(_ app: XCUIApplication,
                             _ screen: String) throws -> (field: XCUIElement, options: XCUIElement) {
        let options = app.webViews.buttons["Select priority or assignee"].firstMatch
        let field = app.webViews.textViews
            // "Add a task to <list>", or "Add task" where the column is narrow (an iPad in portrait).
            .matching(NSPredicate(format: "placeholderValue BEGINSWITH %@ AND placeholderValue CONTAINS %@",
                                  "Add", "task")).firstMatch
        guard waitUntilHittable(options), waitUntilHittable(field) else {
            capture(app, "\(screen)-web-unreached")
            throw UITestFailure("The web's list shows no quick add")
        }
        return (field, options)
    }

    /// Tap the words out on the on-screen keyboard, then wait until the field is showing them.
    @MainActor
    private func type(_ text: String, in app: XCUIApplication, showing arrived: () -> Bool) -> Bool {
        guard UITestLaunch.tapKeys(text, in: app) else { return false }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !arrived() { Thread.sleep(forTimeInterval: 0.25) }
        return arrived()
    }

    /// The native app, signed in, on list `listId`, chosen from the sidebar as a person would.
    /// (`XCUIApplication.open(_:)` with an `astrid://` link left the app on My Tasks in the
    /// first live run, on the iPhone and the iPad alike.)
    @MainActor
    private func openNative(list listId: String) throws -> XCUIApplication {
        let app = try openNativeSidebar()
        let row = app.descendants(matching: .any).matching(identifier: "sidebar.list.\(listId)").firstMatch
        guard row.waitForExistence(timeout: 10) else {
            capture(app, "native-no-list-row")
            throw UITestFailure("The sidebar has no row for list \(listId)")
        }
        row.tap()
        return app
    }

    /// The native app, signed in, with its sidebar open.
    @MainActor
    private func openNativeSidebar() throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        // `-key value` lands in UserDefaults' argument domain, which `@AppStorage("themeMode")` reads.
        app.launchArguments += [Self.nativeThemeArgument, variant.theme]
        if let tapLog { app.launchEnvironment["ASTRID_TAP_LOG"] = tapLog }
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app, timeout: 20) else {
            capture(app, "native-no-task-list")
            throw UITestFailure("The app never showed its task list")
        }
        showSidebar(app)
        return app
    }

    /// A phone keeps the sidebar behind the menu button, and its rows still read as hittable
    /// while hidden (the first iPhone run tapped a task row through one). So, as
    /// E2EJourneyUITests does: when the content fills the screen, open the sidebar.
    @MainActor
    private func showSidebar(_ app: XCUIApplication) {
        guard contentIsShowing(app) else { return }
        app.buttons.matching(identifier: "taskList.menu").firstMatch.tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, contentIsShowing(app) { Thread.sleep(forTimeInterval: 0.25) }
    }

    @MainActor
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    /// The web's sidebar is showing when the watched list row starts to the right of it. The closed
    /// drawer lies under the content, in place, so its own buttons have on-screen frames and read
    /// as hittable: two live runs passed a drawer that never opened. The page's script measures
    /// the row instead ("watch visible: x 70–380, …"; an open phone drawer pushes it off screen,
    /// "watch hidden: x 390–…").
    @MainActor
    private func webSidebarIsShowing(_ app: XCUIApplication) -> Bool {
        let line = watchLine(app)
        guard let start = line.range(of: ": x "),
              let left = Int(line[start.upperBound...].prefix { $0.isNumber || $0 == "-" })
        else { return false }
        return left > 200
    }

    @MainActor
    private func watchLine(_ app: XCUIApplication) -> String {
        let line = app.staticTexts[Self.watchIdentifier].firstMatch
        return line.exists ? line.label : "no watch line"
    }

    /// The web's menu button, by its name (en.json `navigation.openMenu`).
    @MainActor
    private func webMenuButton(_ app: XCUIApplication) -> XCUIElement {
        app.webViews.buttons["Open menu"].firstMatch
    }

    /// The page reports its layout a moment after its text appears, and an iPad in landscape has
    /// no menu button, so asking once missed a sidebar in plain sight (the first nightly run).
    @MainActor
    private func waitForWebSidebarOrMenu(_ app: XCUIApplication) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        repeat {
            let menu = webMenuButton(app)
            if webSidebarIsShowing(app) || (menu.exists && menu.isHittable) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return false
    }

    /// The task list fills the screen, its menu button at the left edge (the sidebar is hidden).
    @MainActor
    private func contentIsShowing(_ app: XCUIApplication) -> Bool {
        app.buttons.matching(identifier: "taskList.menu").allElementsBoundByIndex
            .contains { $0.isHittable && $0.frame.minX < 40 }
    }

    /// Wait for a sliding sidebar to finish closing over the list, so the capture is the list at
    /// rest. An iPad whose sidebar stays open never meets the condition and waits the 5 seconds out.
    @MainActor
    private func settleSidebar(_ app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !contentIsShowing(app) { Thread.sleep(forTimeInterval: 0.25) }
    }

    @MainActor
    private func openWeb(_ path: String, waitingFor text: String) throws -> XCUIApplication {
        let app = UITestLaunch.makeApp()
        app.launchArguments += [Self.urlArgument, path, Self.fullBleedArgument, Self.themeArgument, variant.theme,
                                Self.watchArgument, text]
        if let tapLog { app.launchEnvironment["ASTRID_TAP_LOG"] = tapLog }
        app.launch()
        guard app.webViews.firstMatch.waitForExistence(timeout: 20) else {
            capture(app, "web-no-web-view")
            throw UITestFailure("The parity check's web view did not appear — is this a Debug build?")
        }
        // WebKit folds a button's lines into its label: a settings row is one button (web ADEV-1134).
        let words = app.webViews.staticTexts[text].firstMatch
        let button = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, !words.exists, !button.exists { Thread.sleep(forTimeInterval: 0.25) }
        guard words.exists || button.exists else {
            capture(app, "web-page-did-not-load")
            let status = app.staticTexts[Self.urlIdentifier].firstMatch.label
            throw UITestFailure("\(path) never showed \"\(text)\" (page says: \"\(status)\")")
        }
        return app
    }

    private func openTask() throws -> UITestFixtures.TaskRef {
        guard let task = fixtures.tasks.classic.first(where: { $0.completed != true }) else {
            throw UITestFailure("The run seeded no open task")
        }
        return task
    }

    /// A task the run seeded under a name of its own (`UITestFixtures.Tasks`).
    private func namedTask(_ name: String) throws -> UITestFixtures.TaskRef {
        guard let task = fixtures.tasks[name] else { throw UITestFailure("The run seeded no \(name) task") }
        return task
    }

    @MainActor
    private func commentComposer(_ app: XCUIApplication) -> XCUIElement {
        app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType == %d OR elementType == %d",
                                  XCUIElement.ElementType.textView.rawValue,
                                  XCUIElement.ElementType.textField.rawValue))
            .matching(NSPredicate(format: "placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                  "comment", "comment"))
            .firstMatch
    }

    /// The whole screen, status bar included on both sides, so the pair lines up pixel for pixel.
    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: settle)
        // A page that crashed says only that it couldn't load; its own error is on this line.
        let errors = app.staticTexts[Self.errorsIdentifier].firstMatch
        if name.hasSuffix("-web-unreached"), errors.exists {
            let log = XCTAttachment(string: errors.label)
            log.name = "\(name) page errors"
            log.lifetime = .keepAlways
            add(log)
            XCTFail("\(name): the page reported \(errors.label.prefix(300))")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "parity-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
