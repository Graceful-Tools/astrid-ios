//  AgentRowTests.swift
//  ADEV-1222: "Agents & Connections: simpler page, same as web (iPhone and Mac half)".
//  The agent row carries one choice, one line and at most one button, as web's does (ADEV-1221).

import XCTest
@testable import Astrid_App

@MainActor
final class AgentRowTests: XCTestCase {
    private var claude: AgentRuntimeRow { AgentRuntimeRow.all.first { $0.id == "claude" }! }

    func testADEV_1222TheChoiceIsInWebsOrder() {
        XCTAssertEqual(AgentOwnership.allCases, [.user, .astrid, .off], "I run it / Astrid runs it / Off")
        XCTAssertEqual(claude.availableOwnerships, [.user, .astrid, .off])
    }

    func testADEV_1222OneButtonAtMostAndNoneWhenOff() {
        XCTAssertEqual(AgentRowAction.offered(ownership: .user, connected: false), .connect)
        XCTAssertEqual(AgentRowAction.offered(ownership: .user, connected: true), .manage)
        XCTAssertNil(AgentRowAction.offered(ownership: .astrid, connected: false),
                     "the missing key is asked for on the row instead")
        XCTAssertEqual(AgentRowAction.offered(ownership: .astrid, connected: true), .manage)
        XCTAssertNil(AgentRowAction.offered(ownership: .off, connected: false))
        XCTAssertNil(AgentRowAction.offered(ownership: .off, connected: true))
    }

    /// The transport picker is gone, so nothing may move an agent off the webhook server it is on.
    func testADEV_1222TappingIRunItKeepsTheWebhookServer() async {
        let service = FakeAgentHubService()
        let model = AgentHubModel(service: service)
        model.modes = ["claude": .webhook]

        let wrote = await model.select(.user, for: claude)

        XCTAssertFalse(wrote)
        XCTAssertTrue(service.updateModeCalls.isEmpty)
        XCTAssertEqual(model.mode(for: claude), .webhook)
    }

    func testADEV_1222TheLineUnderTheChoice() {
        XCTAssertEqual(AgentRowCopy.line(mode: .polling, agent: "Claude"),
                       "Your own Claude app picks up tasks you mark Ready.")
        XCTAssertEqual(AgentRowCopy.line(mode: .api, agent: "Claude"),
                       "\(Brand.appName) does the work in the cloud.")
        XCTAssertEqual(AgentRowCopy.line(mode: .off, agent: "Claude"),
                       "Removed from your lists and hidden when you assign tasks.")
        XCTAssertEqual(AgentRowCopy.line(mode: .webhook, agent: "Claude"),
                       "This agent receives work at a webhook server you host.")
    }

    /// These lines were English in every language until now.
    func testADEV_1222TheWordsAreTranslated() throws {
        let keys = ["settings.agents.api_description", "settings.agents.polling_description",
                    "settings.agents.off_description", "settings.agents.webhook_description",
                    "settings.agents.custom.subtitle", "settings.agents.github.description",
                    "settings.agents.model.description", "settings.agents.guide_link",
                    "settings.agents.download_skill", "settings.agents_connections.api_description",
                    "agents.status.connected", "agents.status.not_connected"]
        let english = try table("en")
        for language in ["de", "es", "fr", "it", "ja", "ko", "nl", "pt", "ru", "zh-Hans", "zh-Hant"] {
            let words = try table(language)
            for key in keys {
                let value = try XCTUnwrap(words[key], "\(key) in \(language)")
                XCTAssertNotEqual(value, english[key], "\(key) is still English in \(language)")
                XCTAssertEqual(arguments(value), arguments(try XCTUnwrap(english[key])), "\(key) in \(language)")
            }
        }
    }

    private func table(_ language: String) throws -> [String: String] {
        let path = "Astrid App/Resources/Localizations/\(language).lproj/Localizable.strings"
        let url = RepositoryLocator.root.appendingPathComponent(path)
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], path)
    }

    /// The placeholders a translation takes, whatever order it puts them in.
    private func arguments(_ text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "%(\\d\\$)?@")
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
            .sorted()
    }
}
