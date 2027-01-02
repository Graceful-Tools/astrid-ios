//  FilteredLineUITests.swift
//  ADEV-1708: with a filter on, a line under the header says so, and its Clear shows every task
//  again, on a list and on a project. No account: both are stand-ins (`UITestProject`).

import XCTest

final class FilteredLineUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func test_adev1708_aProjectsFilteredLineSaysSoAndClears() throws {
        launch([UITestLaunch.projectBoardArgument, UITestLaunch.projectFiltersArgument])
        XCTAssertTrue(app.buttons["projectView.sort"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 10), "the project drew no tasks")
        XCTAssertFalse(line.exists, "no filter is on")

        app.buttons["projectView.sort"].firstMatch.tap()
        pickHighest()
        app.buttons["projectSortFilters.done"].firstMatch.tap()
        checkTheLine(hides: "Quiet web task", "project list view")
        XCTAssertTrue(text("Urgent web task").exists, "the filter hid the task it should keep")

        // The board has the same line, in the same place.
        let top = line.frame.minY
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 5), "no line on the board")
        XCTAssertEqual(line.frame.minY, top, accuracy: 1)
        attach("project board view")
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()

        // The words open Sort & Filters.
        line.tap()
        XCTAssertTrue(app.buttons["projectSortFilters.done"].firstMatch.waitForExistence(timeout: 5),
                      "the words did not open Sort & Filters")
        app.buttons["projectSortFilters.done"].firstMatch.tap()

        clear.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 5), "Clear did not bring the tasks back")
        XCTAssertTrue(UITestLaunch.waitForDisappearance(line), "the line stayed with no filter on")
        attach("project cleared")
    }

    @MainActor
    func test_adev1708_aListsFilteredLineStaysOverNoMatchingTasksAndClears() throws {
        launch([UITestLaunch.projectBoardArgument, UITestLaunch.projectTasksArgument, "list"])
        try openTheList()
        XCTAssertFalse(line.exists, "no filter is on")

        // No stand-in task has a priority, so this hides them all.
        app.buttons["listSettingsButton"].firstMatch.tap()
        pickHighest()
        app.buttons["Done"].firstMatch.tap()
        checkTheLine(hides: "Project task 1", "list, nothing matches")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear'")).count, 1, "one Clear")

        clear.tap()
        for number in 1...3 {
            XCTAssertTrue(text("Project task \(number)").waitForExistence(timeout: 5), "task \(number) did not come back")
        }
        XCTAssertTrue(UITestLaunch.waitForDisappearance(line), "the line stayed with no filter on")
        attach("list cleared")
    }

    /// The line in the other themes, and at the largest text, where Clear is still on screen.
    @MainActor
    func test_adev1708_clearStaysOnScreenInEveryThemeAndAtTheLargestText() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (theme, size) in [("dark", []), ("ocean", []), ("light", largest)] {
            launch([UITestLaunch.projectBoardArgument, UITestLaunch.projectFiltersArgument, "-themeMode", theme] + size)
            XCTAssertTrue(app.buttons["projectView.sort"].firstMatch.waitForExistence(timeout: 20))
            app.buttons["projectView.sort"].firstMatch.tap()
            pickHighest()
            app.buttons["projectSortFilters.done"].firstMatch.tap()
            XCTAssertTrue(clear.waitForExistence(timeout: 5))
            XCTAssertTrue(clear.isHittable)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(clear.frame), "\(theme): Clear is cut off \(clear.frame)")
            XCTAssertTrue(hide.isHittable, "\(theme): no Hide")
            attach("\(theme)\(size.isEmpty ? "" : " largest text")")
            clear.tap()
            XCTAssertTrue(UITestLaunch.waitForDisappearance(line))
            app.terminate()
        }
    }

    /// ADEV-1740: Hide puts the line away and leaves the filter on; a pull shows it for a moment.
    @MainActor
    func test_adev1740_hideStaysUntilAPullShowsTheLineForAMoment() throws {
        launch([UITestLaunch.projectBoardArgument, UITestLaunch.projectFiltersArgument])
        XCTAssertTrue(app.buttons["projectView.sort"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 10), "the project drew no tasks")
        app.buttons["projectView.sort"].firstMatch.tap()
        pickHighest()
        app.buttons["projectSortFilters.done"].firstMatch.tap()
        checkTheLine(hides: "Quiet web task", "hide offered")
        XCTAssertGreaterThanOrEqual(hide.frame.height, 44)
        XCTAssertGreaterThanOrEqual(hide.frame.width, 44)

        hide.tap()
        XCTAssertTrue(UITestLaunch.waitForDisappearance(line), "Hide left the line")
        XCTAssertFalse(text("Quiet web task").exists, "Hide took the filter off")
        attach("hidden")

        // The board is the same project, so it is hidden there too.
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        XCTAssertFalse(line.waitForExistence(timeout: 2), "the board has the line again")
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()

        XCTAssertTrue(text("Urgent web task").waitForExistence(timeout: 5))
        // A slow, held pull: a quick swipe lets go before the page has moved far enough to refresh.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(line.waitForExistence(timeout: 15), "a pull did not show the line")
        attach("shown after a pull")
        XCTAssertTrue(line.waitForNonExistence(timeout: 20), "the line stayed after the pull")

        // ADEV-1754: the filter taken off, then added again, is an added filter.
        app.buttons["projectView.sort"].firstMatch.tap()
        // Below the sheet's edge, and not drawn until scrolled to.
        let clearAll = app.buttons["projectSortFilters.clear"].firstMatch
        XCTAssertTrue(app.buttons["projectSortFilters.done"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<5 where !(clearAll.exists && clearAll.isHittable) { app.swipeUp() }
        clearAll.tap()
        app.buttons["projectSortFilters.done"].firstMatch.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 5), "Clear did not bring the tasks back")
        app.buttons["projectView.sort"].firstMatch.tap()
        pickHighest()
        app.buttons["projectSortFilters.done"].firstMatch.tap()
        checkTheLine(hides: "Quiet web task", "added again")
    }

    // MARK: -

    @MainActor private var hide: XCUIElement { app.buttons["filteredLine.hide"] }
    @MainActor private var line: XCUIElement { app.buttons["filteredLine"] }
    @MainActor private var clear: XCUIElement { app.buttons["filteredLine.clear"] }

    @MainActor
    private func launch(_ arguments: [String]) {
        app = UITestLaunch.makeApp(offline: true)
        // Nothing hidden by an earlier test.
        app.launchArguments += ["-filteredLine.hidden", "{}"] + arguments
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
    }

    @MainActor
    private func openTheList() throws {
        XCTAssertTrue(text("Project task 1").waitForExistence(timeout: 20), "the project never drew its tasks")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.list.' AND label CONTAINS 'Project list'"))
            .firstMatch
        if !(row.exists && row.isHittable) { app.buttons["taskList.menu"].firstMatch.tap() }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the list is in the sidebar")
        row.tap()
        XCTAssertTrue(app.buttons["listSettingsButton"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(text("Project task 1").waitForExistence(timeout: 10))
    }

    @MainActor
    private func pickHighest() {
        let priority = app.descendants(matching: .any)["sortFilter.filterPriority"].firstMatch
        // At the largest text the row is below the sheet's edge, and not drawn until scrolled to.
        _ = priority.waitForExistence(timeout: 5)
        for _ in 0..<5 where !(priority.exists && priority.isHittable) { app.swipeUp() }
        XCTAssertTrue(priority.exists, "Sort & Filters did not open")
        priority.tap()
        let highest = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'highest'")).firstMatch
        XCTAssertTrue(highest.waitForExistence(timeout: 5), "no Highest among the priorities")
        highest.tap()
    }

    @MainActor
    private func checkTheLine(hides title: String, _ name: String) {
        XCTAssertTrue(line.waitForExistence(timeout: 5), "no line says a filter is on")
        XCTAssertEqual(line.label, "Filters are on: Highest priority.")
        XCTAssertTrue(UITestLaunch.waitForDisappearance(text(title)), "the filter hid nothing")
        XCTAssertTrue(clear.isHittable)
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44)
        XCTAssertGreaterThanOrEqual(clear.frame.width, 44)
        attach(name)
    }

    @MainActor
    private func text(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ADEV-1708 \(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
