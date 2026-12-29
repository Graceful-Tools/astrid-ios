//  ProjectSortFiltersUITests.swift
//  ADEV-1440: a project's header opens Sort & Filters, and a filter set there narrows its tasks.
//  No account: the app opens on a stand-in project with tasks (`UITestProject`).

import XCTest

final class ProjectSortFiltersUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    private func text(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func test_ADEV1440_aFilterSetInTheProjectsSheetNarrowsItsTasks() throws {
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectBoardArgument, UITestLaunch.projectFiltersArgument]
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }

        // List view, where every task is on one screen.
        let sort = app.buttons["projectView.sort"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 20), "no sort button in the project's header")
        attach("ADEV-1440 project board")
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        XCTAssertTrue(text("Urgent web task").waitForExistence(timeout: 10), "the project drew no tasks")
        XCTAssertTrue(text("Quiet web task").exists)

        sort.tap()
        let priority = app.descendants(matching: .any)["sortFilter.filterPriority"].firstMatch
        XCTAssertTrue(priority.waitForExistence(timeout: 5), "the sort button did not open Sort & Filters")
        attach("ADEV-1440 the sheet")
        if !priority.isHittable { app.swipeUp() }
        priority.tap()
        let highest = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'highest'")).firstMatch
        XCTAssertTrue(highest.waitForExistence(timeout: 5), "no Highest among the priorities")
        highest.tap()
        attach("ADEV-1440 the filter set")
        app.buttons["projectSortFilters.done"].firstMatch.tap()

        XCTAssertTrue(UITestLaunch.waitForDisappearance(text("Quiet web task")), "the filter hid nothing")
        XCTAssertTrue(text("Urgent web task").exists, "the filter hid the task it should keep")
        attach("ADEV-1440 filtered")

        // Clear brings them back.
        sort.tap()
        let clear = app.buttons["projectSortFilters.clear"].firstMatch
        // The last row: at the sheet's half height it is not drawn until the form is scrolled.
        XCTAssertTrue(priority.waitForExistence(timeout: 5), "the sheet did not open again")
        for _ in 0..<3 where !(clear.exists && clear.isHittable) { app.swipeUp() }
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "no Clear in the sheet")
        clear.tap()
        app.buttons["projectSortFilters.done"].firstMatch.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 5), "Clear did not bring the tasks back")
    }

    /// ADEV-1451: Board State is a row of a project's sheet too. The stand-in tasks have no status,
    /// so they are all in Inbox: unticking it hides them, and the menu stays open for a second pick.
    @MainActor
    func test_ADEV1451_hidingABoardStateInTheProjectsSheetHidesItsTasks() throws {
        app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectBoardArgument, UITestLaunch.projectFiltersArgument]
        app.launch()
        let local = app.buttons[UITestLaunch.useWithoutAccountIdentifier]
        if local.waitForExistence(timeout: 10) { local.tap() }
        let sort = app.buttons["projectView.sort"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 20), "no sort button in the project's header")
        app.buttons["taskList.viewModeRotator"].firstMatch.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 10), "the project drew no tasks")

        sort.tap()
        XCTAssertTrue(app.descendants(matching: .any)["sortFilter.filterPriority"].firstMatch.waitForExistence(timeout: 5))
        let state = app.descendants(matching: .any)["boardStateFilter"].firstMatch
        for _ in 0..<3 where !(state.exists && state.isHittable) { app.swipeUp() }
        XCTAssertTrue(state.waitForExistence(timeout: 5), "no Board State in the project's sheet")
        state.tap()
        let inbox = app.buttons["Ideas/Inbox"].firstMatch, ready = app.buttons["Ready"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 5), "Inbox is not among the board states")
        inbox.tap()
        attach("ADEV-1451 Inbox unticked")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(ready.exists && ready.isHittable, "the menu closed after one pick")

        // A tap outside closes the menu, which takes every tap until it has gone. On the sheet's
        // title: the status bar's taps never reach the app.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.115)).tap()
        XCTAssertTrue(UITestLaunch.waitForDisappearance(ready), "a tap outside did not close the menu")
        let done = app.buttons["projectSortFilters.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5), "closing the menu closed the sheet too")
        done.tap()
        XCTAssertTrue(UITestLaunch.waitForDisappearance(done), "Done did not close the sheet")
        XCTAssertTrue(UITestLaunch.waitForDisappearance(text("Quiet web task")), "hiding Inbox hid nothing")
        attach("ADEV-1451 Inbox hidden")

        sort.tap()
        let clear = app.buttons["projectSortFilters.clear"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["sortFilter.filterPriority"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<3 where !(clear.exists && clear.isHittable) { app.swipeUp() }
        clear.tap()
        app.buttons["projectSortFilters.done"].firstMatch.tap()
        XCTAssertTrue(text("Quiet web task").waitForExistence(timeout: 5), "Clear did not show the state again")
    }
}
