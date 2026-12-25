//  MacAgentHubUITests.swift
//  Agents & Connections in the Mac's Settings window (ADEV-1222): each agent is one row with the
//  who-runs-it choice, and Connect opens the setup steps directly. The page is its own window, so
//  `parity:check` has no web page of the same size to pair it with; the pictures are attached here.

import XCTest

final class MacAgentHubUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UITestSessionResource.fixtures != nil else {
            throw XCTSkip("Needs a per-run account: run `npm run test:mac:ui`, which mints one.")
        }
    }

    @MainActor
    func testADEV1222_connectOpensTheSetupSteps() throws {
        // Settings opens on the last tab used; `ai` is Agents & Connections.
        let app = MacUITestLaunch.makeApp(arguments: ["-macSettingsTab", "ai"], signedIn: true)
        app.launch()
        XCTAssertTrue(element(app, "sidebar.myTasks").waitForExistence(timeout: 45), "the signed-in shell never appeared")

        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(element(app, "agentRow.claude.ownership").waitForExistence(timeout: 30), "Claude's choice is not on the page")
        let connect = element(app, "agentRow.claude.action")
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "Claude's row has no button")
        let window = app.windows.containing(.any, identifier: "agentRow.claude.ownership").firstMatch
        add(MacWindowEvidence.attachment(of: window, name: "mac-agents"))

        connect.click()
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "Connect opened nothing")
        XCTAssertTrue(sheet.staticTexts["Connect Claude"].waitForExistence(timeout: 5), "the sheet is not Claude's setup")
        add(MacWindowEvidence.attachment(of: sheet, name: "mac-agents-connect"))
        XCTAssertFalse(sheet.radioButtons["Astrid runs it"].exists, "the sheet asks who runs it again")
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
