import AstridCore
import XCTest

/// iOS ADEV-442: the Agents & Connections screen asks core (ADEV-441) where each connection goes
/// and whether each agent is connected, as web's page does.
final class AgentConnectionsRulesTests: XCTestCase {
    private let domain = "astrid.cc"

    func testADEV_442ConnectionWorkingAsAnAgentIsFiledOnItsRow() {
        XCTAssertEqual(CoreRules.agentSection(connectionKind: "oauthClient", actsAs: "claude@astrid.cc",
                                              agentDomain: domain), .agent(rowKey: "claude"))
        // The Codex row answers as either of its two mailboxes.
        XCTAssertEqual(CoreRules.agentSection(connectionKind: "oauthClient", actsAs: "codex@astrid.cc",
                                              agentDomain: domain), .agent(rowKey: "codex"))
    }

    func testADEV_442EveryOtherConnectionHasExactlyOneHome() {
        XCTAssertEqual(CoreRules.agentSection(connectionKind: "authorizedApp", actsAs: nil, agentDomain: domain),
                       .accessAstrid)
        XCTAssertEqual(CoreRules.agentSection(connectionKind: "webhook", actsAs: nil, agentDomain: domain),
                       .astridAccesses)
        XCTAssertEqual(CoreRules.agentSection(connectionKind: "customAgent", actsAs: "bot@astrid.cc",
                                              agentDomain: domain),
                       .agent(rowKey: CoreRules.customAgentsRowKey))
    }

    func testADEV_442RowStatusIsCoresRule() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let off = CoreRules.agentRowStatus(mode: .off, credentialConfigured: true, attached: [],
                                           webhookActive: true, lastWorkedAt: nil, now: now)
        XCTAssertEqual(off?.connected, false)
        XCTAssertEqual(off?.statusKey, "agents.status.not_connected")

        let polling = CoreRules.agentRowStatus(
            mode: .polling, credentialConfigured: false,
            attached: [AgentAttachedConnection(status: "active", lastUsedAt: "2027-01-15T08:00:00Z")],
            webhookActive: false, lastWorkedAt: nil, now: now)
        XCTAssertEqual(polling?.connected, true)
        XCTAssertEqual(polling?.statusKey, "agents.status.connected")
        XCTAssertEqual(polling?.lastSeen, "2027-01-15T08:00:00Z")
    }
}
