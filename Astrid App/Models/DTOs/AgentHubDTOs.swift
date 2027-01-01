//  AgentHubDTOs.swift
//  Wire types for the Agent Hub surfaces that are not per-provider modes (AITD-297):
//  webhook transport, Custom Agents, and the Copilot cloud-agent MCP token.

import Foundation

// MARK: - Webhook transport (astrid-core's `webhookSettings` / `saveWebhook` / `testWebhook`)

/// GET answer. `configured == false` still carries the option lists the editor is built from.
/// The secret is never returned — only `hasSecret`.
struct WebhookSettings: Codable, Equatable {
    static let defaultEvents = ["task.assigned", "comment.created"]
    static let defaultAgents = ["claude", "openai", "gemini", "copilot"]

    let configured: Bool
    var enabled: Bool?
    var webhookUrl: String?
    var hasSecret: Bool?
    var events: [String]?
    var agents: [String]?
    var failureCount: Int?
    var lastFiredAt: String?
    var availableEvents: [String]?
    var availableAgents: [String]?

    static let unconfigured = WebhookSettings(configured: false)

    init(configured: Bool, enabled: Bool? = nil, webhookUrl: String? = nil, hasSecret: Bool? = nil,
         events: [String]? = nil, agents: [String]? = nil, failureCount: Int? = nil,
         lastFiredAt: String? = nil, availableEvents: [String]? = nil, availableAgents: [String]? = nil) {
        self.configured = configured
        self.enabled = enabled
        self.webhookUrl = webhookUrl
        self.hasSecret = hasSecret
        self.events = events
        self.agents = agents
        self.failureCount = failureCount
        self.lastFiredAt = lastFiredAt
        self.availableEvents = availableEvents
        self.availableAgents = availableAgents
    }

    /// Every key is optional on the wire except `configured`, and unknown keys (`meta`,
    /// `maxRetries`, timestamps) are ignored.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        webhookUrl = try c.decodeIfPresent(String.self, forKey: .webhookUrl)
        hasSecret = try c.decodeIfPresent(Bool.self, forKey: .hasSecret)
        events = try c.decodeIfPresent([String].self, forKey: .events)
        agents = try c.decodeIfPresent([String].self, forKey: .agents)
        failureCount = try c.decodeIfPresent(Int.self, forKey: .failureCount)
        lastFiredAt = try c.decodeIfPresent(String.self, forKey: .lastFiredAt)
        availableEvents = try c.decodeIfPresent([String].self, forKey: .availableEvents)
        availableAgents = try c.decodeIfPresent([String].self, forKey: .availableAgents)
    }
}

/// The editor's draft — the same five fields the web editor sends; `WebhookCommands.save` spells
/// it as the core's `saveWebhook`.
struct UpdateWebhookSettingsRequest: Codable, Equatable {
    let webhookUrl: String
    let enabled: Bool
    let regenerateSecret: Bool
    let events: [String]
    let agents: [String]
}

/// PUT answer. `webhookSecret` is present exactly once: on first configuration, or when the
/// caller asked to regenerate it.
struct WebhookSettingsSaveResponse: Codable {
    let success: Bool
    let webhookSecret: String?
    let secretRegenerated: Bool?
    let message: String?
}

/// POST (test-fire) answer.
struct WebhookTestResult: Codable, Equatable {
    let success: Bool
    let message: String?
    let responseTime: Int?
    let statusCode: Int?
    let error: String?
}

// MARK: - Custom Agents (astrid-core's `customAgents` / `registerCustomAgent` / `setCustomAgentPhoto`)

/// One agent the user registered. The server still stores these as `openclaw_worker`; the
/// product name is Custom Agent and the v1 paths use `custom-agents`.
struct CustomAgent: Codable, Identifiable, Equatable {
    let id: String
    let email: String
    let name: String
    var image: String?
    let agentName: String
    let status: String          // "active" or "idle"
    let registeredAt: String
    let lastActiveAt: String?
    let oauthClientId: String?

    // Whose it is and where it works (ADEV-1382). A server from before kinds sends none of these.

    var ownerId: String?
    /// `claude`, `copilot`, `codex`, `gemini`, `muse` or `custom`.
    var kind: String?
    /// The name its owner gave it; nil when it goes by the usual one, which is in `name`.
    var chosenName: String?
    var lists: [Seat]?
    /// The projects it is in (ADEV-1682). A server from before those sends none.
    var projects: [Seat]?

    /// What to call it: its name, or its address where it has none.
    var shownName: String { name.isEmpty ? email : name }

    /// The mark it wears with no picture of its own: its tool's, as on the list's roster.
    var markAsset: String { User.brandImageAsset(forAgentSlug: kind) ?? "ai-openclaw" }

    /// A list or project it is in, and who may give it work there (`AgentWorkFrom`).
    struct Seat: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        var workFrom: String?
    }
}

struct CustomAgentRegistrationAgent: Codable {
    let id: String
    let email: String
    let name: String
    let aiAgentType: String
}

struct CustomAgentRegistrationOAuth: Codable {
    let clientId: String
    let clientSecret: String
    let scopes: [String]
}

struct CustomAgentRegistrationConfig: Codable {
    let sseEndpoint: String
    let apiBase: String
    let tokenEndpoint: String
}

/// The one-time registration answer: the client secret is shown once and never again.
struct CustomAgentRegistrationResult: Codable, Identifiable {
    let agent: CustomAgentRegistrationAgent
    let oauth: CustomAgentRegistrationOAuth
    let config: CustomAgentRegistrationConfig

    var id: String { agent.id }
}

struct CustomAgentUpdateResponse: Codable {
    let success: Bool
    let image: String?
}

// MARK: - Copilot cloud agent token (`POST /api/mcp/user-tokens`)

struct MCPUserTokenRequest: Codable, Equatable {
    let permissions: [String]
    let expiresInDays: Int
    let description: String
    let agent: String

    /// What the web Copilot MCP setup requests: a year-long read/write token minted for the
    /// copilot identity.
    static let copilotCloudAgent = MCPUserTokenRequest(
        permissions: ["read", "write"],
        expiresInDays: 365,
        description: CopilotCloudAgentSetup.tokenDescription,
        agent: "copilot"
    )
}

struct MCPUserTokenResponse: Codable {
    let token: String
    let expiresAt: String?
}
