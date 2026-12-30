import XCTest

/// ADEV-1576: Messages stay at the newest line until the reader scrolls up, whatever changes height:
/// a picture that loads late, the keyboard, a composer that grows. iPhone and iPad, no account.
final class MessagesStayAtBottomUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app = nil
    }

    @MainActor
    func test_ADEV1576_theNewestLineStaysInViewWhenItsPictureLoadsLate() throws {
        openMessages(pictureAfter: 8)
        assertNewestInView("on opening")
        let neighbour = line("Message 30")
        let before = neighbour.exists ? neighbour.frame.minY : nil
        attach("before the picture")
        Thread.sleep(forTimeInterval: 10)
        attach("after the picture")
        assertNewestInView("once its picture loaded")
        // The picture did arrive: what was above it was pushed up, or out.
        if let before, neighbour.exists {
            XCTAssertLessThan(neighbour.frame.minY, before - 100, "the late picture never loaded")
        }
    }

    @MainActor
    func test_ADEV1576_theNewestLineStaysInViewWhileTyping() throws {
        openMessages(pictureAfter: 1)
        Thread.sleep(forTimeInterval: 3)
        let field = UITestLaunch.commentField(app)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard")
        Thread.sleep(forTimeInterval: 2)
        attach("keyboard open")
        assertNewestInView("with the keyboard open")
        let height = field.frame.height
        field.typeText("one\ntwo\nthree\nfour\nfive")
        Thread.sleep(forTimeInterval: 1)
        attach("composer grown")
        XCTAssertGreaterThan(field.frame.height, height + 40, "the composer did not grow")
        assertNewestInView("with five lines in the composer")
    }

    @MainActor
    func test_ADEV1576_aReaderWhoScrolledUpStaysThere() throws {
        openMessages(pictureAfter: 14)
        app.swipeDown()
        app.swipeDown()
        Thread.sleep(forTimeInterval: 2)
        let read = try XCTUnwrap(firstLineInView(), "no message in view")
        let before = line(read).frame.minY
        attach("scrolled up")
        Thread.sleep(forTimeInterval: 13)
        attach("after the picture")
        XCTAssertEqual(line(read).frame.minY, before, accuracy: 2, "\(read) moved under the reader")
    }

    @MainActor
    func test_ADEV1576_loadingEarlierMessagesKeepsThePlace() throws {
        openMessages(pictureAfter: 1)
        let earlier = app.buttons["Load earlier messages"].firstMatch
        for _ in 0..<12 where !(earlier.exists && earlier.isHittable) { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(earlier.isHittable, "never reached the top")
        Thread.sleep(forTimeInterval: 1)
        earlier.tap()
        Thread.sleep(forTimeInterval: 2)
        attach("earlier messages loaded")
        XCTAssertFalse(isInView(line(newest)), "loading older messages threw the reader to the newest")
        XCTAssertTrue(isInView(line("Message 1")), "the line being read left the screen")
    }

    @MainActor
    func test_ADEV1576_sendingGoesToTheNewestFromFurtherUp() throws {
        openMessages(pictureAfter: 1)
        app.swipeDown()
        app.swipeDown()
        let field = UITestLaunch.commentField(app)
        field.tap()
        field.typeText("Sent from up here")
        app.buttons["comment.send"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
        attach("after sending")
        XCTAssertTrue(isInView(line("Sent from up here")), "a message just sent is out of view")
    }

    // MARK: -

    private let newest = "The newest message"

    @MainActor
    private func openMessages(pictureAfter seconds: Int) {
        app = UITestLaunch.makeApp(offline: true)
        // A session nobody answers for: Messages asks for one, and the rest of the run has no account.
        app.launchArguments += [UITestLaunch.messagesArgument(late: seconds), UITestLaunch.cookieArgument, "offline"]
            + UITestLaunch.onScreenKeyboardArguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(UITestLaunch.waitForTaskList(app, timeout: 20), "the task list never appeared")
        if UIDevice.current.userInterfaceIdiom == .phone {
            app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        }
        XCTAssertTrue(line("Message 30").waitForExistence(timeout: 10) || line("Message 1").exists,
                      "the conversation never appeared")
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    private func line(_ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// Between the header and the composer, not merely in the tree.
    @MainActor
    private func isInView(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return frame.minY > app.windows.firstMatch.frame.minY + 100
            && frame.maxY <= UITestLaunch.commentField(app).frame.minY
    }

    @MainActor
    private func firstLineInView() -> String? {
        (1...30).map { "Message \($0)" }.first { isInView(line($0)) }
    }

    @MainActor
    private func assertNewestInView(_ when: String) {
        XCTAssertTrue(isInView(line(newest)), "the newest line is out of view \(when)")
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
