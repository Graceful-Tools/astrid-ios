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

    /// An agent added in Project settings is on both of the project's lists, where it is taken out in
    /// the project and not on the list; taken out, it is on neither.
    @MainActor
    func testADEV1685_anAgentAddedToTheProjectIsOnItsListsUntilRemoved() throws {
        let app = UITestLaunch.makeApp(offline: true)
        app.launchArguments += [UITestLaunch.projectPeopleArgument]
        openProjectSettings(app)

        let add = app.buttons["sharedAgents.ui-test-agent.add"].firstMatch
        let remove = app.buttons["sharedAgents.ui-test-agent.remove"].firstMatch
        XCTAssertTrue(app.staticTexts["Cathy Project"].waitForExistence(timeout: 15))
        for _ in 0..<4 where !add.exists || !add.isHittable { app.swipeUp() }
        attach(app, "project-settings-agents")
        add.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "the agent did not join the project")
        attach(app, "project-settings-agent-added")

        app.buttons["Project & Agents"].firstMatch.tap()
        attach(app, "project-settings-project-agents")
        app.buttons["projectSettings.done"].firstMatch.tap()

        for list in ["ui-test-people-list", "ui-test-people-copy"] {
            openSettings(ofList: list, app)
            openMembers(app)
            XCTAssertTrue(app.staticTexts["Claude Shared"].waitForExistence(timeout: 15), "the agent is not on \(list)")
            XCTAssertFalse(remove.exists, "an agent here through the project is not the list's to remove")
            attach(app, "agent-on-\(list)")
            app.buttons["listSettings.done"].firstMatch.tap()
        }

        openProject(app)
        for _ in 0..<4 where !remove.exists || !remove.isHittable { app.swipeUp() }
        remove.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 15), "the agent is still in the project")
        app.buttons["projectSettings.done"].firstMatch.tap()
        openSettings(ofList: "ui-test-people-copy", app)
        openMembers(app)
        XCTAssertTrue(app.staticTexts["Cathy Project"].waitForExistence(timeout: 15))
        for _ in 0..<4 where !add.exists { app.swipeUp() }
        XCTAssertTrue(add.exists, "the list does not offer the agent again")
    }

    /// A list's settings open on Filters.
    @MainActor
    private func openMembers(_ app: XCUIApplication) {
        let members = app.buttons["Members"].firstMatch
        XCTAssertTrue(members.waitForExistence(timeout: 10), "the list's settings have no Members tab")
        members.tap()
    }

    /// Launches the app, opens the stand-in project from the sidebar and its settings from the gear.
    @MainActor
    private func openProjectSettings(_ app: XCUIApplication) {
        app.launch()
        openProject(app)
    }

    @MainActor
    private func openProject(_ app: XCUIApplication) {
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
        openSettings(ofList: "ui-test-people-list", app)
    }

    @MainActor
    private func openSettings(ofList id: String, _ app: XCUIApplication) {
        // Opened from the header, unless an iPad shows the sidebar already. A tap can land while the
        // sidebar is still sliding in, so it is made again until the list is open.
        let menu = app.buttons["taskList.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the app never reached its lists")
        let row = app.descendants(matching: .any).matching(identifier: "sidebar.list.\(id)").firstMatch
        let settings = app.buttons.matching(identifier: "listSettingsButton")
        // Once even when another list is open and has a gear of its own.
        for attempt in 0..<4 where attempt == 0 || !settings.firstMatch.exists {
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
