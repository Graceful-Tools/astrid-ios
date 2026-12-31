//  ProjectPeopleUITests.swift
//  ADEV-1583: a list's people from its project, and adding somebody to the whole of it. The person,
//  list and project are the app's stand-ins (`UITestProjectPeople`), so it needs no account and no
//  server: the core draws the groups, and the app plays the server's answer to the add.

import XCTest

final class ProjectPeopleUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testADEV1583_addingSomebodyToTheWholeProject() throws {
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectPeopleArgument]
        app.launch()

        // Opened from the header, unless an iPad shows the sidebar already. A tap can land while the
        // sidebar is still sliding in, so it is made again until the list is open.
        let menu = app.buttons["taskList.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the app never reached its lists")
        let row = app.descendants(matching: .any).matching(identifier: "sidebar.list.ui-test-people-list").firstMatch
        let settings = app.buttons.matching(identifier: "listSettingsButton")
        for _ in 0..<4 where !settings.firstMatch.exists {
            if !row.exists || !row.isHittable { menu.tap() }
            XCTAssertTrue(row.waitForExistence(timeout: 10), "the stand-in list is not in the sidebar")
            Thread.sleep(forTimeInterval: 1)
            UITestLaunch.tapCenter(row)
            _ = settings.firstMatch.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(settings.firstMatch.exists, "the list has no settings button")
        let gear = settings.allElementsBoundByIndex.first { $0.isHittable } ?? settings.firstMatch
        gear.tap()
        let members = app.buttons["Members"].firstMatch
        if members.waitForExistence(timeout: 10), members.isHittable { members.tap() }

        XCTAssertTrue(app.staticTexts["Cathy Project"].waitForExistence(timeout: 15), "nobody from the project")
        XCTAssertTrue(app.staticTexts["Sam Guest"].exists, "nobody from the list")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Cathy Project'")).count, 1)
        attach(app, "project-people-groups")

        let add = app.buttons["membership.addMember"].firstMatch
        for _ in 0..<4 where !add.isHittable { app.swipeUp() }
        add.tap()
        let email = app.textFields["addMember.email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 10), "Add opened nothing")
        email.tap()
        email.typeText("new@example.com")

        let onlyList = app.buttons["Only this list"].firstMatch
        XCTAssertTrue(onlyList.waitForExistence(timeout: 5), "it does not ask where")
        XCTAssertTrue(onlyList.isSelected, "this list comes first")
        app.buttons["The whole project"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Launch'")).firstMatch
            .waitForExistence(timeout: 5), "it does not say what the whole project includes")
        attach(app, "project-people-add")
        app.buttons["addMember.add"].firstMatch.tap()

        let added = app.staticTexts["new@example.com"].firstMatch
        for _ in 0..<4 where !added.waitForExistence(timeout: 4) { app.swipeDown() }
        XCTAssertTrue(added.exists, "the person added to the project is not in its group")
        attach(app, "project-people-added")
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
