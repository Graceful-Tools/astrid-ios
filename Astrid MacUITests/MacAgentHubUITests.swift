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

    /// "I run it" for Messages with GitHub Copilot chosen starts with GitHub's own sign-in. Needs a
    /// server that offers the choice (web's `messages_own_computer` flag).
    @MainActor
    func testADEV1437_copilotsFirstStepIsGitHubsSignIn() throws {
        let app = MacUITestLaunch.makeApp(arguments: ["-macSettingsTab", "ai"], signedIn: true)
        app.launch()
        XCTAssertTrue(element(app, "sidebar.myTasks").waitForExistence(timeout: 45), "the signed-in shell never appeared")
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(element(app, "agentRow.claude.ownership").waitForExistence(timeout: 30), "the page never loaded")
        let window = app.windows.containing(.any, identifier: "agentRow.claude.ownership").firstMatch
        let page = window.scrollViews.firstMatch
        let choice = element(app, "agentRow.astrid.ownership")
        for _ in 0..<20 where !(choice.exists && choice.isHittable) { page.scroll(byDeltaX: 0, deltaY: -150) }
        guard choice.exists else { throw XCTSkip("The server does not offer this account the Messages choice") }
        choice.radioButtons["I run it"].firstMatch.click()

        let copilot = element(app, "agentRow.astrid.agent").radioButtons["GitHub Copilot"].firstMatch
        XCTAssertTrue(copilot.waitForExistence(timeout: 20), "nothing asks which agent")
        for _ in 0..<10 where !copilot.isHittable { page.scroll(byDeltaX: 0, deltaY: -150) }
        copilot.click()
        let step = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@", "gh auth login", "gh auth login")).firstMatch
        let shown = step.waitForExistence(timeout: 5)
        for _ in 0..<10 where shown && !step.isHittable { page.scroll(byDeltaX: 0, deltaY: -150) }
        add(MacWindowEvidence.attachment(of: window, name: "mac-messages-copilot"))
        XCTAssertTrue(shown, "the first step is not Copilot's sign-in")
    }

    /// "Just mine" goes to the steps under the agent's own name, and the list's Members tab then
    /// takes that agent and says who can give it work (ADEV-1382).
    @MainActor
    func testADEV1382_yourOwnAgentIsSetUpAndJoinsAList() throws {
        let app = MacUITestLaunch.makeApp(arguments: ["-macSettingsTab", "ai"], signedIn: true)
        app.launch()
        XCTAssertTrue(element(app, "sidebar.myTasks").waitForExistence(timeout: 45), "the signed-in shell never appeared")
        app.typeKey(",", modifierFlags: .command)
        let connect = element(app, "agentRow.claude.action")
        XCTAssertTrue(connect.waitForExistence(timeout: 30), "Claude's row has no button")
        let window = app.windows.containing(.any, identifier: "agentRow.claude.ownership").firstMatch
        connect.click()
        let sheet = window.sheets.firstMatch
        let mine = element(app, "ownAgent.mine")
        let asked = mine.waitForExistence(timeout: 20)
        add(MacWindowEvidence.attachment(of: sheet, name: "mac-own-agent-choice"))
        XCTAssertTrue(asked, "the setup does not ask whose agent it is")
        XCTAssertTrue(element(app, "ownAgent.shared").exists, "the shared agent is offered beside it")
        mine.click()
        let hint = app.staticTexts["To use it on a list, add it in that list's settings, under Members."].firstMatch
        let made = hint.waitForExistence(timeout: 20)
        add(MacWindowEvidence.attachment(of: sheet, name: "mac-own-agent-steps"))
        XCTAssertTrue(made, "the steps for a new agent do not say where to add it to a list")

        // A fresh launch, so the list's settings read the agent from the server.
        app.terminate()
        let again = MacUITestLaunch.makeApp(signedIn: true)
        again.launch()
        let name = try XCTUnwrap(UITestSessionResource.fixtures).lists.main.name
        XCTAssertTrue(again.staticTexts[name].firstMatch.waitForExistence(timeout: 45), "the run's list is not in the sidebar")
        again.staticTexts[name].firstMatch.click()
        let gear = element(again, "board.listSettings")
        XCTAssertTrue(gear.waitForExistence(timeout: 15), "the list has no settings button")
        gear.click()
        let settings = again.popovers.firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "the gear opened nothing")
        let members = settings.descendants(matching: .any).matching(NSPredicate(format: "label == 'Members' OR title == 'Members'")).firstMatch
        XCTAssertTrue(members.waitForExistence(timeout: 10), "list settings has no Members tab")
        members.click()
        let join = yourAgents(again, "add")
        let offered = join.waitForExistence(timeout: 20)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-your-agents-before"))
        XCTAssertTrue(offered, "Members does not offer your own agent")
        join.click()
        let joined = yourAgents(again, "workFrom").waitForExistence(timeout: 20)
        add(MacWindowEvidence.attachment(of: settings, name: "mac-your-agents-on-the-list"))
        XCTAssertTrue(joined, "on the list, it does not say who can give it work")
        XCTAssertTrue(yourAgents(again, "remove").exists, "it cannot be taken off again")
    }

    /// A control in the "Your agents" section: its identifier holds the agent's id, made by the server.
    @MainActor
    private func yourAgents(_ app: XCUIApplication, _ control: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'yourAgents.' AND identifier ENDSWITH %@", ".\(control)"))
            .firstMatch
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
