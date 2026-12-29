import XCTest

/// ADEV-1439: a long press selects in a project as it does in a list: in the project's list view, on
/// its board and on a list's board. Driven in the running app because these are gestures, and the
/// long press that selects a card also begins its drag. The project is a stand-in with tasks of its
/// own (`UITestProjectTasks`), so this needs no account.
final class ProjectTouchSelectionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app = nil
    }

    @MainActor
    func testADEV1439_projectListView_longPressSelects_andATapAddsASecond() throws {
        launch(view: "list")
        XCTAssertTrue(UITestLaunch.quickAddField(app).waitForExistence(timeout: 5))
        try selectTwo()
        XCTAssertFalse(UITestLaunch.quickAddField(app).exists, "the bar stands in the composer's place")
        app.buttons["selection.clear"].tap()
        XCTAssertTrue(UITestLaunch.quickAddField(app).waitForExistence(timeout: 5), "and gives it back")
        XCTAssertTrue(title(1).exists)
        UITestLaunch.tapCenter(title(1))
        XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "with nothing selected a tap opens the task")
    }

    @MainActor
    func testADEV1439_projectBoard_longPressSelects_andATapAddsASecond() throws {
        launch(view: "board")
        try selectTwo()
        // The bar's actions reach the cards: a delete asks for both, then takes them off the board.
        app.buttons["selection.delete"].tap()
        let confirm = app.alerts.buttons["Delete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete asks first")
        confirm.tap()
        XCTAssertTrue(UITestLaunch.waitForDisappearance(title(1)), "the first card is gone")
        XCTAssertTrue(UITestLaunch.waitForDisappearance(title(2)), "the second card is gone")
        XCTAssertTrue(title(3).exists, "the one not selected stays")
        XCTAssertTrue(UITestLaunch.waitForDisappearance(app.buttons["selection.edit"]))
        UITestLaunch.tapCenter(title(3))
        XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "with nothing selected a tap opens the card")
    }

    /// The press that picks a card up is a long press too. The drag to the edge turns the board to
    /// the next column, the drop puts the card there, and nothing is left selected.
    @MainActor
    func testADEV1439_aCardStillDragsToTheNextColumn_andIsNotLeftSelected() throws {
        launch(view: "board")
        dragFirstCardToNextColumn()
    }

    @MainActor
    func testADEV1439_theBoardStillPagesSideways() throws {
        launch(view: "board")
        let columns = columnTitles
        XCTAssertGreaterThan(columns.count, 0)
        let first = try XCTUnwrap(columns.first { onScreen($0) }?.label)
        title(1).swipeLeft()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let now = try XCTUnwrap(columnTitles.first { onScreen($0) }?.label)
        XCTAssertNotEqual(now, first, "a swipe that starts on a card turns the board")
        XCTAssertFalse(app.buttons["selection.edit"].exists, "and selects nothing")
    }

    /// The same cards on the list's own board.
    @MainActor
    func testADEV1439_listBoard_longPressSelects_andACardStillDrags() throws {
        launch(view: "board")
        app.buttons["taskList.menu"].firstMatch.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.list.' AND label CONTAINS 'Project list'"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the list is in the sidebar")
        row.tap()
        XCTAssertTrue(UITestLaunch.waitForTaskList(app))
        XCTAssertTrue(title(1).waitForExistence(timeout: 10))
        if columnTitles.isEmpty {
            // List, messages and board: with three views the switch is a menu.
            app.buttons["taskList.viewModeRotator"].firstMatch.tap()
            let board = app.buttons["Board"].firstMatch
            XCTAssertTrue(board.waitForExistence(timeout: 5), "no Board among the list's views")
            board.tap()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        picture("list-board")
        XCTAssertFalse(columnTitles.isEmpty, "the list shows its board")
        showTheCards()
        try selectTwo()
        app.buttons["selection.clear"].tap()
        XCTAssertTrue(UITestLaunch.waitForDisappearance(app.buttons["selection.edit"]))
        dragFirstCardToNextColumn()
    }

    // MARK: -

    @MainActor
    private func launch(view: String) {
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectBoardArgument, UITestLaunch.projectTasksArgument, view]
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        XCTAssertTrue(title(1).waitForExistence(timeout: 20), "the project never drew its tasks")
        XCTAssertTrue(title(3).waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        showTheCards()
    }

    /// A board may rest on Waiting, the column before the one the cards are in.
    @MainActor
    private func showTheCards() {
        if !onScreen(title(1)) {
            app.windows.firstMatch.swipeLeft()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        }
        XCTAssertTrue(onScreen(title(1)), "the cards' column is showing")
    }

    @MainActor
    private func title(_ number: Int) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                             UITestLaunch.taskRowIdentifier, "Project task \(number)")).firstMatch
    }

    /// A long press on one task and a tap on another: two selected, and neither opened.
    @MainActor
    private func selectTwo() throws {
        title(1).press(forDuration: 1.0)
        let edit = app.buttons["selection.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "a long press brings the selection bar up")
        XCTAssertFalse(app.buttons["Copy task id"].exists, "and opens no menu")
        XCTAssertTrue(edit.label.contains("1"), "one is selected: \(edit.label)")
        UITestLaunch.tapCenter(title(2))
        XCTAssertTrue(UITestLaunch.waitForLabel(edit, contains: "2", timeout: 5), "a tap adds the second: \(edit.label)")
        XCTAssertFalse(UITestLaunch.taskDetailHeader(app).exists, "and does not open it")
        XCTAssertTrue(title(1).isSelected && title(2).isSelected, "both read as selected")
        XCTAssertFalse(title(3).isSelected)
        picture("two-selected")
    }

    @MainActor
    private var columnTitles: [XCUIElement] {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'board.column.'"))
            .allElementsBoundByIndex
    }

    @MainActor
    private func onScreen(_ element: XCUIElement) -> Bool {
        app.windows.firstMatch.frame.contains(CGPoint(x: element.frame.midX, y: element.frame.midY))
    }

    @MainActor
    private func dragFirstCardToNextColumn() {
        let from = columnTitles.first { onScreen($0) }?.label
        let window = app.windows.firstMatch
        let card = title(1)
        let y = card.frame.midY / window.frame.height
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 1.0, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: y)),
            withVelocity: .slow, thenHoldForDuration: 2.0)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        picture("after-drag")
        let now = columnTitles.first { onScreen($0) }?.label
        XCTAssertNotEqual(now, from, "the drag turned the board to the next column")
        XCTAssertTrue(card.exists && onScreen(card), "the card is in the column it was dropped on")
        // A column well off screen is not drawn at all.
        XCTAssertFalse(title(2).exists && onScreen(title(2)), "the others stayed behind")
        XCTAssertFalse(app.buttons["selection.edit"].exists, "a dragged card is not left selected")
        XCTAssertEqual(app.alerts.count, 0, "and the move was not refused")
    }

    @MainActor
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
