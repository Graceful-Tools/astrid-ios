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

    /// Picking a row up to nest it is a long press too: it still drags, and dropping it does not
    /// leave it selected.
    @MainActor
    func testADEV1327_aRowStillDragsOntoAnother_andIsNotLeftSelected() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        guard UITestLaunch.waitForTaskList(app), UITestLaunch.waitForFirstVisibleRow(app) != nil else {
            throw UITestFailure("Task list with rows not visible")
        }
        let rows = UITestLaunch.visibleRows(app)
        guard rows.count >= 3 else { throw XCTSkip("needs three task rows on screen") }
        let center = CGVector(dx: 0.5, dy: 0.5)
        let titles = app.staticTexts.matching(identifier: UITestLaunch.taskRowIdentifier)
        let dragged = titles.element(boundBy: 0).label
        let title = titles.matching(NSPredicate(format: "label == %@", dragged)).firstMatch
        let indentBefore = title.frame.minX

        rows[0].coordinate(withNormalizedOffset: center).press(
            forDuration: 1.0, thenDragTo: rows[2].coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.6)

        let nested = expectation(for: NSPredicate { _, _ in title.exists && title.frame.minX > indentBefore + 8 },
                                 evaluatedWith: nil)
        wait(for: [nested], timeout: 8)
        picture("nested-by-drag")
        XCTAssertFalse(app.buttons["selection.edit"].exists, "a drag does not leave the row selected")
    }
}
