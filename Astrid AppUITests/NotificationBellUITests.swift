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
