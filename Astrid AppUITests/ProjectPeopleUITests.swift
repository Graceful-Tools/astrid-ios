//  ProjectPeopleUITests.swift
//  ADEV-1583: a list's people from its project, and adding somebody to the whole of it. The person,
//  list and project are the app's stand-ins (`UITestProjectPeople`), so it needs no account and no
//  server: the core draws the groups, and the app plays the server's answer to the add.

import XCTest

final class ProjectPeopleUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    /// A project admin with no seat on the list opens its Admin tab and renames it there. Delete is
    /// its owner's alone, so it is not offered.
    @MainActor
    func testADEV1631_aProjectAdminRenamesAListAndIsNotOfferedDelete() throws {
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectPeopleArgument, UITestLaunch.projectAdminArgument]
        openListSettings(app)

        let admin = app.buttons["Admin"].firstMatch
        XCTAssertTrue(admin.waitForExistence(timeout: 10), "a project admin has no Admin tab")
        admin.tap()
        let name = app.textFields["List name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the Admin tab did not open")
        name.tap()
        name.typeText(" Team")
        let renamed = try XCTUnwrap(name.value as? String)
        XCTAssertTrue(renamed.contains("Team"), "the name was not typed: \(renamed)")
        attach(app, "project-admin-tab")
        for _ in 0..<6 { app.swipeUp() }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Delete list'")).firstMatch.exists,
                       "only the list's owner may delete it")
        attach(app, "project-admin-tab-end")

        app.buttons["listSettings.done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[renamed].firstMatch.waitForExistence(timeout: 10), "the new name was not kept")
    }

    @MainActor
    func testADEV1583_addingSomebodyToTheWholeProject() throws {
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectPeopleArgument]
        openListSettings(app)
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

    /// Project settings ▸ Members: add somebody to the whole project, make them an admin, remove them.
    @MainActor
    func testADEV1679_projectSettingsAddsChangesAndRemovesAPerson() throws {
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectPeopleArgument]
        openProjectSettings(app)

        XCTAssertTrue(app.staticTexts["Cathy Project"].waitForExistence(timeout: 15), "it does not open on Members")
        XCTAssertFalse(app.staticTexts["Sam Guest"].exists, "somebody on one list only is not in the project")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'From Launch'")).firstMatch.exists,
                       "one group needs no heading")
        attach(app, "project-settings-members")

        app.buttons["membership.addMember"].firstMatch.tap()
        let email = app.textFields["addMember.email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 10), "Add opened nothing")
        email.tap()
        email.typeText("new@example.com")
        XCTAssertFalse(app.buttons["Only this list"].exists, "there is no list to choose")
        XCTAssertTrue(app.staticTexts["projectPeople.wholeProjectNote"].firstMatch.exists,
                      "it does not say what the whole project includes")
        attach(app, "project-settings-add")
        app.buttons["addMember.add"].firstMatch.tap()

        let actions = app.buttons["projectPeople.actions.ui-test-added"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 15), "the person added is not in the group")
        attach(app, "project-settings-added")

        let admins = app.staticTexts.matching(NSPredicate(format: "label == 'Admin'"))
        let before = admins.count
        actions.tap()
        let role = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Launch'")).firstMatch
        XCTAssertTrue(role.waitForExistence(timeout: 5), "the menu has no role to change")
        attach(app, "project-settings-actions")
        role.tap()
        // The tab strip has an Admin of its own; the menu's is the last drawn.
        let choices = app.buttons.matching(NSPredicate(format: "label == 'Admin'"))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        try XCTUnwrap(choices.allElementsBoundByIndex.last { $0.isHittable }, "Admin is not offered").tap()
        let changed = expectation(for: NSPredicate { _, _ in admins.count > before }, evaluatedWith: nil)
        wait(for: [changed], timeout: 15)
        attach(app, "project-settings-admin-role")

        actions.tap()
        let remove = app.buttons["Remove from Launch"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "the menu has no removal")
        remove.tap()
        // The menu's closes before the question's, which has the same words, opens.
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "removing did not ask first")
        attach(app, "project-settings-remove")
        remove.tap()
        XCTAssertTrue(actions.waitForNonExistence(timeout: 15), "the person is still in the project")
        XCTAssertTrue(app.staticTexts["Cathy Project"].exists)

        let admin = app.buttons["Admin"].firstMatch
        admin.tap()
        XCTAssertTrue(app.buttons["projectSettings.edit"].firstMatch.waitForExistence(timeout: 10),
                      "Admin has not what project settings had")
        attach(app, "project-settings-admin")
    }

    /// Launches the app, opens the stand-in project from the sidebar and its settings from the gear.
    @MainActor
    private func openProjectSettings(_ app: XCUIApplication) {
        app.launch()
        let menu = app.buttons["taskList.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the app never reached its lists")
        let row = app.buttons["sidebar.project.open.ui-test-people-project"].firstMatch
        let gear = app.buttons["projectView.settings"].firstMatch
        for _ in 0..<4 where !gear.exists {
            if !row.exists || !row.isHittable { menu.tap() }
            XCTAssertTrue(row.waitForExistence(timeout: 10), "the stand-in project is not in the sidebar")
            Thread.sleep(forTimeInterval: 1)
            UITestLaunch.tapCenter(row)
            _ = gear.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(gear.exists, "the project has no settings button")
        gear.tap()
    }

    /// Launches the app and opens the stand-in list's settings from its header.
    @MainActor
    private func openListSettings(_ app: XCUIApplication) {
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
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
