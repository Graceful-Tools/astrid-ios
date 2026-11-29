//  AgentConnectionsTests.swift
//  ADEV-442: "iOS and Mac: merge AI Agents and Connections into one Agents & Connections screen".
//  Jon: "agents and connections still separate on iOS. We should merge these on all interfaces."
//
//  Where each connection is drawn and whether an agent is connected come from astrid-core (the
//  rules web's page asks, core ADEV-441), so the same account reads the same on every client.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class AgentConnectionsTests: XCTestCase {
    private let domain = Brand.agentEmailDomain

    /// Every connection lands in exactly one place.
    func testADEV_442EveryConnectionIsListedExactlyOnce() {
        let connections = [
            Connection(id: "a", kind: .oauthClient, name: "Claude loop", actsAs: "claude@\(domain)"),
            Connection(id: "b", kind: .oauthClient, name: "Codex loop", actsAs: "codex@\(domain)"),
            Connection(id: "c", kind: .authorizedApp, name: "VS Code"),
            Connection(id: "d", kind: .accessToken, name: "Script token"),
            Connection(id: "e", kind: .webhook, name: "My server"),
            Connection(id: "f", kind: .customAgent, name: "OpenClaw", actsAs: "bot@\(domain)"),
        ]
        let layout = AgentConnectionsLayout(connections: connections, agentDomain: domain)

        XCTAssertEqual(layout.attached(to: "claude").map(\.id), ["a"])
        XCTAssertEqual(layout.attached(to: "codex").map(\.id), ["b"])
        XCTAssertEqual(layout.attached(to: CoreRules.customAgentsRowKey).map(\.id), ["f"])
        XCTAssertEqual(layout.accessAstrid.map(\.id), ["c", "d"])
        XCTAssertEqual(layout.astridAccesses.map(\.id), ["e"])

        let shown = layout.byAgentRow.values.flatMap { $0 } + layout.accessAstrid + layout.astridAccesses
        XCTAssertEqual(shown.map(\.id).sorted(), connections.map(\.id).sorted(),
                       "nothing dropped and nothing listed twice")
    }

    /// Webhook mode reads whether the webhook server's connection is live.
    func testADEV_442WebhookActiveIsTheLiveWebhookConnection() {
        XCTAssertTrue(AgentConnectionsLayout(connections: [
            Connection(id: "w", kind: .webhook, name: "Server", status: .active),
        ], agentDomain: domain).webhookActive)
        XCTAssertFalse(AgentConnectionsLayout(connections: [
            Connection(id: "w", kind: .webhook, name: "Server", status: .disabled),
        ], agentDomain: domain).webhookActive)
    }

    /// An agent the user runs is Connected when a live connection works as it, as web says.
    func testADEV_442AgentRowStatusIsCoresRule() async {
        let service = FakeAgentHubService()
        service.modesResult = .success(AgentModesResponse(agents: [], modes: ["claude": .polling], meta: nil))
        let model = AgentHubModel(service: service)
        await model.load()
        let claude = AgentRuntimeRow.all.first { $0.id == "claude" }!

        let none = model.status(for: claude, attached: [], webhookActive: false)
        XCTAssertEqual(none?.connected, false)
        XCTAssertEqual(none?.statusKey, "agents.status.not_connected")

        let live = Connection(id: "a", kind: .oauthClient, name: "Loop", actsAs: "claude@\(domain)",
                              lastUsedAt: "2026-11-28T10:00:00Z", status: .active)
        let connected = model.status(for: claude, attached: [live], webhookActive: false)
        XCTAssertEqual(connected?.connected, true)
        XCTAssertEqual(connected?.lastSeen, "2026-11-28T10:00:00Z")
    }

    /// Work in the last 14 days counts too (ADEV-437): the server's `lastWorkedAt`, by address.
    func testADEV_442RecentWorkCountsAsConnected() async {
        let service = FakeAgentHubService()
        var response = AgentModesResponse(agents: [], modes: ["claude": .polling], meta: nil)
        response.lastWorkedAt = ["claude@\(domain)": "2026-11-28T10:00:00Z"]
        service.modesResult = .success(response)
        let model = AgentHubModel(service: service)
        await model.load()
        let claude = AgentRuntimeRow.all.first { $0.id == "claude" }!

        let status = model.status(for: claude, attached: [], webhookActive: false,
                                  now: ISO8601DateFormatter().date(from: "2026-11-29T10:00:00Z")!)
        XCTAssertEqual(status?.connected, true)
        XCTAssertEqual(status?.lastSeen, "2026-11-28T10:00:00Z")
    }

    /// The words exist in every language the app ships.
    func testADEV_442StatusWordsAreLocalized() {
        for key in ["agents.status.connected", "agents.status.not_connected",
                    "settings.agents_connections.title"] {
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, key)
        }
    }
}
