import Foundation

/// Agents & Connections (iOS ADEV-442): astrid-core's `agent_connections` rules (core ADEV-441),
/// the ones web's page already asks. The apps draw; which section a connection is shown in and
/// whether an agent is connected are decided once, there.

/// Where a connection is shown. Every connection lands in exactly one place.
public enum AgentConnectionSection: Equatable, Hashable, Sendable {
    /// On the agent row with this key (`claude`, `codex`, ..., or `custom-agents`).
    case agent(rowKey: String)
    /// "Can access Astrid": a tool that works as the user.
    case accessAstrid
    /// "Astrid can access": a server Astrid calls out to.
    case astridAccesses
}

/// Who runs an agent, as core names it.
public enum AgentConnectionMode: String, Encodable, Sendable {
    case api, polling, webhook, off
}

/// A connection filed on an agent row, as the status reads it.
public struct AgentAttachedConnection: Encodable, Equatable, Sendable {
    public let status: String
    public let lastUsedAt: String?

    public init(status: String, lastUsedAt: String?) {
        self.status = status
        self.lastUsedAt = lastUsedAt
    }
}

/// Connected or not for one agent row, and when it was last seen.
public struct AgentRowStatus: Decodable, Equatable, Sendable {
    public let connected: Bool
    /// `agents.status.connected` / `agents.status.not_connected`, said by the app.
    public let statusKey: String
    /// ISO instant of the latest use; nil when never.
    public let lastSeen: String?

    public init(connected: Bool, statusKey: String, lastSeen: String?) {
        self.connected = connected
        self.statusKey = statusKey
        self.lastSeen = lastSeen
    }
}

extension CoreRules {
    /// The custom-agents row's key: every Custom Agent connection is filed there.
    public static let customAgentsRowKey = "custom-agents"

    /// The section for a connection of `connectionKind` (`webhook`, `customAgent`, `oauthClient`,
    /// ...) that works as `actsAs`. Nil only when the core could not answer.
    public static func agentSection(connectionKind: String, actsAs: String?,
                                    agentDomain: String) -> AgentConnectionSection? {
        let request = AgentSectionRequest(connectionKind: connectionKind, actsAs: actsAs,
                                          agentDomain: agentDomain)
        guard let answer = try? ask(request, as: AgentSectionAnswer.self) else { return nil }
        switch answer.section {
        case "agent": return answer.rowKey.map { .agent(rowKey: $0) }
        case "access-astrid": return .accessAstrid
        case "astrid-accesses": return .astridAccesses
        default: return nil
        }
    }

    /// Connected or not for one agent row (the ADEV-437 rule), and when it was last seen. Nil only
    /// when the core could not answer.
    public static func agentRowStatus(mode: AgentConnectionMode, credentialConfigured: Bool,
                                      attached: [AgentAttachedConnection], webhookActive: Bool,
                                      lastWorkedAt: String?, now: Date) -> AgentRowStatus? {
        let request = AgentRowStatusRequest(mode: mode, credentialConfigured: credentialConfigured,
                                            attached: attached, webhookActive: webhookActive,
                                            lastWorkedAt: lastWorkedAt, now: now)
        return try? ask(request, as: AgentRowStatus.self)
    }
}

private struct AgentSectionRequest: Encodable {
    let kind = "agentSection"
    let connectionKind: String
    let actsAs: String?
    let agentDomain: String
}

private struct AgentSectionAnswer: Decodable {
    let section: String
    let rowKey: String?
}

private struct AgentRowStatusRequest: Encodable {
    let kind = "agentRowStatus"
    let mode: AgentConnectionMode
    let credentialConfigured: Bool
    let attached: [AgentAttachedConnection]
    let webhookActive: Bool
    let lastWorkedAt: String?
    let now: Date
}
