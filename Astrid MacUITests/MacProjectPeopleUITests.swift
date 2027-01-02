//  MacProjectPeopleUITests.swift
//  ADEV-1583 on the Mac: a list's people from its project, and adding somebody to the whole of it.
//  The iPhone and iPad twin is `ProjectPeopleUITests`; both use the app's stand-in person and project.

import XCTest

final class MacProjectPeopleUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testADEV1583_addingSomebodyToTheWholeProject() throws {
        let app = MacUITestLaunch.makeApp(arguments: ["-uiTestProjectPeople", "-uiTestOffline"])
        app.launch()
        let list = app.staticTexts["Design"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 45), "the stand-in list is not in the sidebar")
        list.click()

        let gear = element(app, "board.listSettings")
        XCTAssertTrue(gear.waitForExistence(timeout: 15), "the list has no settings button")
        gear.click()
        let settings = app.popovers.firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "the gear opened nothing")
        let members = settings.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Members' OR title == 'Members'")).firstMatch
        XCTAssertTrue(members.waitForExistence(timeout: 10), "list settings has no Members tab")
        members.click()

        let cathy = person(settings, "Cathy Project")
        let shown = cathy.waitForExistence(timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-people-groups"))
        XCTAssertTrue(shown, "nobody from the project")
        XCTAssertTrue(person(settings, "Sam Guest").exists, "nobody from the list")

        let email = settings.textFields.firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5), "there is nowhere to invite")
        email.click()
        email.typeText("new@example.com")
        let whole = settings.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'The whole project' OR title == 'The whole project'")).firstMatch
        XCTAssertTrue(whole.waitForExistence(timeout: 5), "it does not ask where")
        whole.click()
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-people-add"))
        settings.buttons["Invite"].firstMatch.click()

        let joined = person(settings, "new@example.com").waitForExistence(timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-people-added"))
        XCTAssertTrue(joined, "the person added to the project is not in its group")
    }

    /// Project settings ▸ Members, from the gear in the project's title bar: add somebody to the whole
    /// project, make them an admin, remove them.
    @MainActor
    func testADEV1679_projectSettingsAddsChangesAndRemovesAPerson() throws {
        let app = MacUITestLaunch.makeApp(arguments: ["-uiTestProjectPeople", "-uiTestOffline"])
        app.launch()
        // A list header reads out as one element, its name joined with its chevron's.
        let project = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.project.ui-test-people-project'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 45), "the stand-in project is not in the sidebar")
        project.click()
        let gear = element(app, "projectView.settings")
        XCTAssertTrue(gear.waitForExistence(timeout: 15), "the project has no settings button")
        gear.click()
        let settings = app.popovers.firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "the gear opened nothing")

        let opened = person(settings, "Cathy Project").waitForExistence(timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-settings-members"))
        XCTAssertTrue(opened, "it does not open on Members")
        XCTAssertFalse(person(settings, "Sam Guest").exists, "somebody on one list only is not in the project")
        XCTAssertFalse(text(settings, "From Launch").exists, "one group needs no heading")

        let email = settings.textFields.firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5), "there is nowhere to invite")
        email.click()
        email.typeText("new@example.com")
        XCTAssertTrue(element(app, "projectPeople.wholeProjectNote").exists, "it does not say what the whole project includes")
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-settings-add"))
        settings.buttons["Invite"].firstMatch.click()

        let actions = element(app, "projectPeople.actions.ui-test-added")
        let joined = actions.waitForExistence(timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-settings-added"))
        XCTAssertTrue(joined, "the person added is not in the group")

        let admins = settings.staticTexts.matching(NSPredicate(format: "label == 'Admin' OR value == 'Admin'"))
        let before = admins.count
        actions.click()
        try XCTUnwrap(openMenuItem(app, "Launch"), "the menu has no role to change").hover()
        try XCTUnwrap(openMenuItem(app, "Admin"), "Admin is not offered").click()
        let changed = expectation(for: NSPredicate { _, _ in admins.count > before }, evaluatedWith: nil)
        wait(for: [changed], timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-settings-admin-role"))

        actions.click()
        try XCTUnwrap(openMenuItem(app, "Remove from Launch"), "the menu has no removal").click()
        let confirm = app.buttons["Remove from Launch"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "removing did not ask first")
        confirm.click()
        XCTAssertTrue(actions.waitForNonExistence(timeout: 15), "the person is still in the project")
        XCTAssertTrue(person(settings, "Cathy Project").exists)

        let adminTab = settings.buttons.matching(identifier: "projectSettings.tabs")
            .matching(NSPredicate(format: "label == 'Admin'")).firstMatch
        XCTAssertTrue(adminTab.waitForExistence(timeout: 5), "project settings has no Admin tab")
        adminTab.click()
        XCTAssertTrue(element(app, "projectSettings.edit").waitForExistence(timeout: 10),
                      "Admin has not what project settings had")
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-settings-admin"))
    }

    /// ADEV-1692: ⌘K finds a project by name, and Return opens it as its sidebar header does.
    @MainActor
    func testADEV1692_thePaletteOpensAProject() throws {
        let app = MacUITestLaunch.makeApp(arguments: ["-uiTestProjectPeople", "-uiTestOffline"])
        app.launch()
        let list = app.staticTexts["Design"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 45), "the stand-in list is not in the sidebar")
        list.click()
        XCTAssertFalse(element(app, "projectView.settings").exists, "a project is open before one was chosen")

        app.typeKey("k", modifierFlags: .command)
        let box = app.sheets.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), "⌘K opened nothing")
        box.typeText("laun")
        let row = element(app, "palette.project.ui-test-people-project")
        let found = row.waitForExistence(timeout: 10)
        add(MacWindowEvidence.attachment(of: app.sheets.firstMatch, name: "mac-palette-project"))
        XCTAssertTrue(found, "the project is not found by name")
        box.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element(app, "projectView.settings").waitForExistence(timeout: 15), "the project did not open")
    }

    /// Somebody's row. It is a button that opens their profile, read out as "CP, Cathy Project,
    /// cathy@example.com", so the name is part of its label and not a text of its own (ADEV-1621).
    @MainActor
    private func person(_ scope: XCUIElement, _ nameOrEmail: String) -> XCUIElement {
        scope.buttons.matching(NSPredicate(format: "label CONTAINS %@", nameOrEmail)).firstMatch
    }

    /// An item of the menu that is open. The menu bar's closed menus hold items too, and the Window
    /// menu lists the project's window by the same name, with no size until it is opened.
    @MainActor
    private func openMenuItem(_ app: XCUIApplication, _ title: String) -> XCUIElement? {
        let named = app.menuItems.matching(NSPredicate(format: "title == %@", title))
        let deadline = Date().addingTimeInterval(8)
        repeat {
            if let open = named.allElementsBoundByIndex.first(where: { $0.exists && !$0.frame.isEmpty }) { return open }
        } while Date() < deadline
        return nil
    }

    @MainActor
    private func text(_ scope: XCUIElement, _ words: String) -> XCUIElement {
        scope.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", words, words)).firstMatch
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
