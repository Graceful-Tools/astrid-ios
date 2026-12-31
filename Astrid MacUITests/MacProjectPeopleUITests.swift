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

        let cathy = text(settings, "Cathy Project")
        let shown = cathy.waitForExistence(timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-people-groups"))
        XCTAssertTrue(shown, "nobody from the project")
        XCTAssertTrue(text(settings, "Sam Guest").exists, "nobody from the list")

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

        let joined = text(settings, "new@example.com").waitForExistence(timeout: 15)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-project-people-added"))
        XCTAssertTrue(joined, "the person added to the project is not in its group")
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
