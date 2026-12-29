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
}
