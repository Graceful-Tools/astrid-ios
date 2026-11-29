//  ConnectionCatalogTests.swift
//  ADEV-467: "iOS and Mac: Connect an agent and Add a connection from core's catalog". The flows
//  pick among core's entries and fill a snippet; they never write their own steps.

import AstridCore
import XCTest
@testable import Astrid_App

final class ConnectionCatalogTests: XCTestCase {
    private let catalog = ConnectionCatalogRules.catalog()
    private let allOn = ServerCapabilities.Integrations()

    /// Each agent row's "I run it" finds its harness in the catalog.
    func testADEV_467EveryAgentRowHasAHarnessToConnect() {
        let expected = ["claude": "claude-code", "codex": "codex", "copilot": "copilot",
                        "muse": "muse", "gemini": "gemini-cli"]
        for row in AgentRuntimeRow.all {
            let entry = ConnectionCatalogRules.harnessEntry(forMailbox: row.pollMailbox, in: catalog,
                                                           integrations: allOn)
            XCTAssertEqual(entry?.id, expected[row.id], row.id)
        }
    }

    /// "Astrid runs it" is the key field for the row's provider; Copilot signs in instead.
    func testADEV_467AstridRunsItIsTheRowsProviderKey() {
        for row in AgentRuntimeRow.all where !row.usesOAuth && !row.isHarnessOnly {
            let entry = ConnectionCatalogRules.providerEntry(forService: row.service, in: catalog)
            XCTAssertEqual(entry?.method, "provider-key", row.id)
        }
    }

    /// Add: one direction, the main list without the "Something else" entries, and search.
    func testADEV_467AddListsByDirectionAndSearch() {
        let inbound = ConnectionCatalogRules.addList(catalog, inbound: true, query: "", integrations: allOn)
        XCTAssertTrue(inbound.allSatisfy(\.isInbound))
        XCTAssertFalse(inbound.contains { $0.isUnderSomethingElse })
        let somethingElse = ConnectionCatalogRules.addList(catalog, inbound: true, query: "",
                                                           somethingElse: true, integrations: allOn)
        XCTAssertTrue(somethingElse.contains { $0.id == "webhook-server" })
        let outbound = ConnectionCatalogRules.addList(catalog, inbound: false, query: "", integrations: allOn)
        XCTAssertTrue(outbound.allSatisfy { !$0.isInbound })
        XCTAssertTrue(outbound.contains { $0.method == "provider-key" })

        let cursor = ConnectionCatalogRules.addList(catalog, inbound: true, query: "CURSOR", integrations: allOn)
        XCTAssertEqual(cursor.map(\.id), ["cursor"])
        XCTAssertTrue(ConnectionCatalogRules.addList(catalog, inbound: true, query: "zzz-nothing",
                                                     integrations: allOn).isEmpty)
    }

    /// A deployment that switches a capability off does not offer its entries.
    func testADEV_467CapabilitySwitchesHideEntries() {
        var noMCP = allOn
        noMCP.mcp = false
        let inbound = ConnectionCatalogRules.addList(catalog, inbound: true, query: "", integrations: noMCP)
        XCTAssertFalse(inbound.contains { $0.id == "claude-code" })
        XCTAssertNil(ConnectionCatalogRules.harnessEntry(forMailbox: "claude", in: catalog, integrations: noMCP))
    }

    /// Snippets: the connect command and MCP URL from the origin, templates filled.
    func testADEV_467SnippetsAreFilled() throws {
        let origin = "https://example.test/"
        let claude = try XCTUnwrap(catalog.first { $0.id == "claude-code" })
        XCTAssertEqual(ConnectionCatalogRules.snippet(claude, origin: origin, mailbox: "claude"),
                       "claude mcp add --transport http \(Brand.wordmark.lowercased()) https://example.test/mcp")
        let cursor = try XCTUnwrap(catalog.first { $0.id == "cursor" })
        XCTAssertEqual(ConnectionCatalogRules.snippet(cursor, origin: origin, mailbox: nil), "https://example.test/mcp")
        let actions = try XCTUnwrap(catalog.first { $0.id == "github-actions" })
        let workflow = try XCTUnwrap(ConnectionCatalogRules.snippet(actions, origin: origin, mailbox: "codex"))
        XCTAssertFalse(workflow.contains("{origin}") || workflow.contains("{mailbox}"))
        XCTAssertTrue(workflow.contains("https://example.test"))
        XCTAssertTrue(workflow.contains("codex"))
    }

    /// "Works as you, or as an agent?" is asked only of a tool that can be either.
    func testADEV_467WorksAsIsAskedOnlyWhenThereIsAChoice() throws {
        let claude = try XCTUnwrap(catalog.first { $0.id == "claude-code" })
        XCTAssertTrue(ConnectionCatalogRules.asksWorksAs(claude))
        let rest = try XCTUnwrap(catalog.first { $0.id == "rest-api" })
        XCTAssertFalse(ConnectionCatalogRules.asksWorksAs(rest), "works as the user only")
        let sdk = try XCTUnwrap(catalog.first { $0.id == "astrid-sdk" })
        XCTAssertTrue(ConnectionCatalogRules.agentMailboxes(sdk).isEmpty, "custom is not a mailbox")
    }

    func testADEV_467FlowWordsAreLocalized() {
        for key in ["connect", "manage", "add", "test", "something_else", "add_empty", "works_as_me"] {
            let full = "settings.agents_connections.\(key)"
            XCTAssertNotEqual(NSLocalizedString(full, comment: ""), full, full)
        }
    }
}
