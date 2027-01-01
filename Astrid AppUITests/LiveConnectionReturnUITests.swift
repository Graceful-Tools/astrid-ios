import XCTest

/// A change made while nobody was using the app is there on return (ADEV-1676).
///
/// Long by nature: core closes the live connection 5 minutes after the app is hidden, and the
/// server keeps changes for 15, so neither absence can be made short. Not part of the suite; run it
/// by name when the live connection changes:
///
///     npm run test:ui -- --only LiveConnectionReturnUITests
///
/// The change is a comment because no sync pass brings comments. It can only arrive by the live
/// connection's replay (away for less than the server keeps) or by the app reading the open thread
/// again (away for more).
final class LiveConnectionReturnUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestLaunch.makeApp()
    }

    override func tearDownWithError() throws { app = nil }

    /// Closed at 5 minutes, the comment written after that, back at 6: the server replays it.
    @MainActor
    func testACommentWrittenWhileAwayForSixMinutesIsThereOnReturn() throws {
        try leaveAndReturn(after: 6 * 60)
    }

    /// Back at 21 minutes: the comment is older than the 15 the server keeps.
    @MainActor
    func testACommentWrittenWhileAwayForTwentyOneMinutesIsThereOnReturn() throws {
        try leaveAndReturn(after: 21 * 60)
    }

    @MainActor
    private func leaveAndReturn(after away: TimeInterval) throws {
        let fixtures = try XCTUnwrap(UITestLaunch.fixtures, "needs a per-run account: npm run test:ui")
        let task = try XCTUnwrap(fixtures.tasks["withComment"], "the run's seeded task with a comment")
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        XCTAssertNotNil(UITestLaunch.waitForFirstVisibleRow(app, timeout: 20), "the seeded tasks are listed")
        let row = try XCTUnwrap(UITestLaunch.waitForCreatedTask(app, titled: task.title, timeout: 15),
                                "\(task.title) is on screen")
        UITestLaunch.tapCenter(row)
        XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "the task is open")

        XCUIDevice.shared.press(.home)
        let left = Date()
        let words = "Written while away \(fixtures.runId) \(Int(away))"
        wait(until: left.addingTimeInterval(5 * 60 + 20))
        try UITestAPI.addCommentFromAnotherDevice(words, taskId: task.id)
        wait(until: left.addingTimeInterval(away))

        app.activate()
        let comment = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        let arrived = comment.waitForExistence(timeout: 30)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Back after \(Int(away)) seconds"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(arrived, "the comment written while away is on screen")

        // And the connection is live again, not only caught up.
        let live = "Written on return \(fixtures.runId) \(Int(away))"
        try UITestAPI.addCommentFromAnotherDevice(live, taskId: task.id)
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", live)).firstMatch
            .waitForExistence(timeout: 20), "a comment written after the return arrives by itself")
    }

    private func wait(until date: Date) {
        while Date() < date { Thread.sleep(forTimeInterval: min(5, max(0.1, date.timeIntervalSinceNow))) }
    }
}
