import XCTest

/// ADEV-750, ADEV-1327: select several tasks by touch. A long press selects the row with no menu,
/// then each tap adds or removes a task, and the bar in quick add's place edits or deletes them
/// all; with nothing selected a tap opens the task again. Driven in the running app because this
/// is a gesture: the rule tests cannot show the press, the tap or the bar.
final class TouchSelectionUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestLaunch.makeApp()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    /// Whether the row reads as selected. The trait is stamped on the row's pieces, as its
    /// identifier is, so ask them.
    @MainActor
    private func isSelected(_ row: XCUIElement) -> Bool {
        row.descendants(matching: .any)
            .matching(identifier: UITestLaunch.taskRowIdentifier)
            .allElementsBoundByIndex
            .contains { $0.isSelected }
    }

    @MainActor
    private func waitForSelected(_ row: XCUIElement, _ expected: Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isSelected(row) == expected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return isSelected(row) == expected
    }

    @MainActor
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testADEV1327_longPressSelects_theBarReplacesQuickAdd_andSetsPriorityOnAll() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app), UITestLaunch.waitForFirstVisibleRow(app) != nil else {
            throw UITestFailure("Task list with rows not visible")
        }
        let rows = UITestLaunch.visibleRows(app)
        guard rows.count >= 2 else { throw XCTSkip("needs two task rows on screen") }
        let first = rows[0], second = rows[1]
        let quickAdd = UITestLaunch.quickAddField(app)
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 5))

        // The press must not cost the list its scrolling: a drag that starts on a row still moves it.
        let top = first.frame.minY
        rows[1].swipeUp(velocity: .slow)
        XCTAssertTrue(!first.exists || first.frame.minY < top - 5, "the list scrolled")
        XCTAssertFalse(app.buttons["selection.edit"].exists, "a scroll is not a long press")
        app.swipeDown()
        XCTAssertTrue(UITestLaunch.waitForFirstVisibleRow(app) != nil)
        XCTAssertEqual(first.frame.minY, top, accuracy: 2, "back at the top")

        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0)
        XCTAssertTrue(waitForSelected(first, true), "a long press selects the row")
        XCTAssertFalse(app.buttons["Copy task id"].exists, "and opens no menu")
        let edit = app.buttons["selection.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the selection bar is up")
        XCTAssertFalse(quickAdd.exists, "in quick add's place")

        UITestLaunch.tapCenter(second)
        XCTAssertTrue(waitForSelected(second, true), "a tap adds a row while something is selected")
        XCTAssertFalse(UITestLaunch.taskDetailHeader(app).exists, "and does not open it")
        picture("selection-bar")

        edit.tap()
        XCTAssertTrue(app.buttons["sheet.close"].waitForExistence(timeout: 5))
        picture("quick-set")
        let low = app.buttons["Low"]
        XCTAssertTrue(low.waitForExistence(timeout: 5), "the quick set offers priority")
        low.tap()
        let set = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: low)
        wait(for: [set], timeout: 5)
        picture("quick-set-low")
        app.buttons["sheet.close"].tap()

        let delete = app.buttons["selection.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "still selected after the edit")
        delete.tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "Delete asks first")
        picture("delete-asks")
        cancel.tap()

        app.buttons["selection.clear"].tap()
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 5), "quick add is back once nothing is selected")
        guard let open = UITestLaunch.waitForFirstVisibleRow(app) else { throw UITestFailure("no row") }
        UITestLaunch.tapCenter(open)
        XCTAssertTrue(UITestLaunch.waitForTaskDetail(app), "with nothing selected a tap opens the task")
    }

    /// Picking a row up to nest it is a long press too: dropping it does not
    /// leave it selected, wherever it lands.
    @MainActor
    func testADEV1327_aRowPickedUpAndDragged_isNotLeftSelected() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app), UITestLaunch.waitForFirstVisibleRow(app) != nil else {
            throw UITestFailure("Task list with rows not visible")
        }
        let rows = UITestLaunch.visibleRows(app)
        guard rows.count >= 3 else { throw XCTSkip("needs three task rows on screen") }
        let titles = app.staticTexts.matching(identifier: UITestLaunch.taskRowIdentifier)
        let dragged = titles.element(boundBy: 0).label
        let title = titles.matching(NSPredicate(format: "label == %@", dragged)).firstMatch
        let indentBefore = title.frame.minX
        let center = CGVector(dx: 0.5, dy: 0.5)

        rows[0].coordinate(withNormalizedOffset: center).press(
            forDuration: 1.0, thenDragTo: rows[2].coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.6)

        XCTAssertTrue(UITestLaunch.quickAddField(app).waitForExistence(timeout: 5), "quick add is back")
        XCTAssertFalse(app.buttons["selection.edit"].exists, "a drag does not leave the row selected")
        picture("after-drag")

        // The drop nested the row (ADEV-1342). Left that way it changes what the next test drags.
        XCTAssertTrue(waitForIndent(title) { $0 > indentBefore + 8 }, "the drop nested the row")
        dragToTopLevel(title)
        XCTAssertTrue(waitForIndent(title) { $0 <= indentBefore + 1 }, "the row is back at top level")
    }

    /// Whether the row's title comes to sit at an indent `matches` accepts.
    @MainActor
    private func waitForIndent(_ title: XCUIElement, _ matches: (CGFloat) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if title.exists, matches(title.frame.minX) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return title.exists && matches(title.frame.minX)
    }

    /// Drop a nested row on another row's leading edge, which takes it out one level.
    @MainActor
    private func dragToTopLevel(_ title: XCUIElement) {
        let lastRow = UITestLaunch.visibleRows(app)[3]
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 1.0, thenDragTo: lastRow.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.6)),
            withVelocity: .slow, thenHoldForDuration: 0.6)
    }

    /// ADEV-1342: a manually sorted list still reorders by drag, with no nesting target in the way.
    @MainActor
    func testADEV1342_aManuallySortedListStillReorders() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app), UITestLaunch.waitForFirstVisibleRow(app) != nil else {
            throw UITestFailure("Task list with rows not visible")
        }
        try sortMyTasks(from: "Auto", to: "Manual")
        let rows = UITestLaunch.visibleRows(app)
        guard rows.count >= 3 else { throw XCTSkip("needs three task rows on screen") }
        let titles = app.staticTexts.matching(identifier: UITestLaunch.taskRowIdentifier)
        let dragged = titles.element(boundBy: 0).label
        let title = titles.matching(NSPredicate(format: "label == %@", dragged)).firstMatch
        let before = title.frame
        let center = CGVector(dx: 0.5, dy: 0.5)

        rows[0].coordinate(withNormalizedOffset: center).press(
            forDuration: 1.0, thenDragTo: rows[2].coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.6)
        // Past the snap back a refused move makes.
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        picture("after-reorder")
        let after = title.frame
        try sortMyTasks(from: "Manual", to: "Auto")
        XCTAssertGreaterThan(after.minY, before.minY + 40, "\(dragged) moved down the list and stayed")
        XCTAssertEqual(after.minX, before.minX, accuracy: 1, "and was not nested")
    }

    @MainActor
    private func sortMyTasks(from: String, to: String) throws {
        app.buttons["myTasksFilterButton"].tap()
        let sort = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", from)).firstMatch
        guard sort.waitForExistence(timeout: 5) else { throw UITestFailure("no sort picker showing \(from)") }
        sort.tap()
        let choice = app.buttons[to].firstMatch
        guard choice.waitForExistence(timeout: 5) else { throw UITestFailure("the sort picker has no \(to)") }
        choice.tap()
        app.buttons["Done"].firstMatch.tap()
        guard UITestLaunch.waitForFirstVisibleRow(app) != nil else { throw UITestFailure("no rows after sorting") }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    /// ADEV-1342: dropping a row on another makes it that row's subtask, so it is drawn indented;
    /// dropping it on a row's leading edge takes it back out.
    @MainActor
    func testADEV1342_aRowDroppedOnAnother_becomesItsSubtask() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app), UITestLaunch.waitForFirstVisibleRow(app) != nil else {
            throw UITestFailure("Task list with rows not visible")
        }
        let rows = UITestLaunch.visibleRows(app)
        guard rows.count >= 3 else { throw XCTSkip("needs three task rows on screen") }
        let titles = app.staticTexts.matching(identifier: UITestLaunch.taskRowIdentifier)
        let dragged = titles.element(boundBy: 0).label
        let title = titles.matching(NSPredicate(format: "label == %@", dragged)).firstMatch
        let indentBefore = title.frame.minX
        let center = CGVector(dx: 0.5, dy: 0.5)
        picture("before-nesting")

        rows[0].coordinate(withNormalizedOffset: center).press(
            forDuration: 1.0, thenDragTo: rows[2].coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.6)

        _ = waitForIndent(title) { $0 > indentBefore + 8 }
        picture("after-nesting")
        XCTAssertTrue(title.exists, "the dragged task is still in the list")
        XCTAssertGreaterThan(title.frame.minX, indentBefore + 8, "\(dragged) is indented under its new parent")

        dragToTopLevel(title)
        _ = waitForIndent(title) { $0 <= indentBefore + 1 }
        picture("after-outdent")
        XCTAssertEqual(title.frame.minX, indentBefore, accuracy: 1, "\(dragged) is back at top level")
        XCTAssertTrue(UITestLaunch.quickAddField(app).exists, "and nothing is left selected")
    }
}
