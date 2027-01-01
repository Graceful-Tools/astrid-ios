import XCTest

/// ADEV-1407: the sidebar's bell, tapped in the running app, iPhone and iPad. On an iPad its list
/// opened above the bell, where there is no room, and showed only a strip of its header.
final class NotificationBellUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        app = nil
    }

    @MainActor
    func test_ADEV1407_theListHasRoomAndARowOpensItsTask() throws {
        try openList(.portrait)
    }

    /// Jon's screenshot: landscape, the lists beside a board.
    @MainActor
    func test_ADEV1407_theListHasRoomInLandscapeOnAnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("An iPad layout test.") }
        try openList(.landscapeLeft)
    }

    /// ADEV-1704: a mention in a list's messages opens them, from another list and again over that
    /// list's own board, which is where the list opens by itself.
    @MainActor
    func test_ADEV1704_aChatMentionOpensItsListsMessages() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("An iPad shows messages in a pane.") }
        let fixtures = try XCTUnwrap(UITestLaunch.fixtures, "the run has no fixtures")
        let list = try XCTUnwrap(fixtures.lists.board, "the run has no board list")
        app = UITestLaunch.makeApp()
        app.launchArguments += [UITestLaunch.notificationsArgument, "none",
                                UITestLaunch.notificationsChatArgument, list.id]
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertTrue(UITestLaunch.waitForFirstVisibleRow(app, timeout: 20) != nil, "the task list never appeared")

        try openMention(in: list)
        attach("ADEV-1704 messages from My Tasks")

        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        let board = app.buttons["Board"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 5), "the view menu offers no board")
        board.tap()
        XCTAssertTrue(waitForView("Board"), "the list did not turn to its board")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(waitForView("Board"), "the messages came back by themselves")

        try openMention(in: list)
        attach("ADEV-1704 messages over the board")
    }

    @MainActor
    private func openMention(in list: UITestFixtures.ListRef) throws {
        app.buttons["taskList.menu"].firstMatch.tap()
        let bell = app.buttons["sidebar.notifications"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 5), "no bell in the sidebar")
        Thread.sleep(forTimeInterval: 1)  // the drawer's spring
        UITestLaunch.tapCenter(bell)
        let row = app.buttons.matching(identifier: "notifications.row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the list did not open")
        XCTAssertTrue(row.label.contains("mentioned you"), "the first row that opens something is \(row.label)")
        Thread.sleep(forTimeInterval: 1)
        UITestLaunch.tapCenter(row)

        XCTAssertTrue(waitForView("Messages"), "the row did not open messages")
        let title = app.descendants(matching: .any).matching(identifier: UITestLaunch.taskListTitleIdentifier).firstMatch
        XCTAssertTrue(UITestLaunch.waitForLabel(title, contains: list.name), "another list's messages: \(title.label)")
        XCTAssertTrue(UITestLaunch.waitForDisappearance(app.buttons["notifications.markAllRead"].firstMatch),
                      "the list of notifications stayed open over the messages")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["taskList.menu"].firstMatch.isHittable, "the drawer stayed open")
    }

    /// What the header's view switch says the list shows.
    @MainActor
    private func waitForView(_ name: String) -> Bool {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", name),
                                              object: app.buttons["taskList.viewModeRotator"].firstMatch)
        return XCTWaiter().wait(for: [shown], timeout: 10) == .completed
    }

    @MainActor
    private func openList(_ orientation: UIDeviceOrientation) throws {
        XCUIDevice.shared.orientation = orientation
        app = UITestLaunch.makeApp()
        let task = UITestLaunch.fixtures?.tasks.classic.first { $0.completed != true }
        app.launchArguments += [UITestLaunch.notificationsArgument, task?.id ?? "none"]
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")

        let bell = app.buttons["sidebar.notifications"].firstMatch
        // Portrait's drawer is in the tree, "hittable", behind the list while it is shut.
        if orientation == .portrait || !bell.waitForExistence(timeout: 3) {
            app.buttons["taskList.menu"].firstMatch.tap()
        }
        XCTAssertTrue(bell.waitForExistence(timeout: 5), "no bell in the sidebar")
        Thread.sleep(forTimeInterval: 1)  // the drawer's spring
        let bellFrame = bell.frame
        UITestLaunch.tapCenter(bell)

        let markAll = app.buttons["notifications.markAllRead"].firstMatch
        XCTAssertTrue(markAll.waitForExistence(timeout: 5), "the list did not open")
        Thread.sleep(forTimeInterval: 1)
        attach("ADEV-1407 list open")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertGreaterThanOrEqual(markAll.frame.minY, bellFrame.midY, "the list opened above the bell")
        }
        // Rows a person can see and tap, not rows that merely exist.
        let rows = app.buttons.matching(identifier: "notifications.row")
        let seen = rows.allElementsBoundByIndex.filter { $0.isHittable }.count
        XCTAssertGreaterThanOrEqual(seen, 4, "the list has no room for its rows")

        try XCTSkipIf(task == nil, "The run has no fixtures, so there is no task to open.")
        UITestLaunch.tapCenter(rows.firstMatch)
        XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "the row did not open its task")
        attach("ADEV-1407 task opened")
        XCTAssertFalse(markAll.exists, "the list stayed open over the task")
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
