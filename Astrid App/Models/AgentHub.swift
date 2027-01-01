//  AgentHub.swift
//  The ownership-first model behind the Agent Hub on iOS and Mac (AITD-297).
//
//  Mirrors astrid-web components/agent-hub.tsx. Per provider row the FIRST question is who owns
//  the runtime — Astrid, the user, or nobody.
//  Storage stays the explicit four-state `AgentExecutionMode` (api | polling | webhook | off);
//  ownership is DERIVED for display and is never written to the server. Pull and push fail
//  differently, which is why the wire keeps polling and webhook distinct.

import AstridCore
import Foundation

// MARK: - Ownership

/// Who operates the runtime. Presentation only — see the file header. The order is the one the
/// choice is drawn in, on web too (ADEV-1221).
enum AgentOwnership: String, CaseIterable, Identifiable {
    /// The user runs it: a polling harness or a webhook server they host.
    case user
    /// Astrid runs it server-side with the provider's credential.
    case astrid
    /// Out of every picker; saved keys and settings are kept.
    case off

    var id: String { rawValue }

    init(mode: AgentExecutionMode) {
        switch mode {
        case .api: self = .astrid
        case .off: self = .off
        case .polling, .webhook: self = .user
        }
    }

    var localizedLabel: String {
        switch self {
        case .astrid:
            return String(format: NSLocalizedString("settings.agents.ownership.astrid", comment: ""), Brand.appName)
        case .user:
            return NSLocalizedString("settings.agents.ownership.user", comment: "")
        case .off:
            return NSLocalizedString("settings.agents.ownership.off", comment: "")
        }
    }

    var systemImage: String {
        switch self {
        case .astrid: return "cloud"
        case .user: return "terminal"
        case .off: return "nosign"
        }
    }

    /// The mode to write when the user picks `ownership` while the row is in `current`.
    ///
    /// `nil` means nothing changes — in particular re-selecting "I run it" must not clobber a
    /// webhook transport the user already chose. Entering "I run it" from api/off writes
    /// `polling`, as web does. A webhook server is made from Add > Something else (ADEV-1222).
    static func modeToWrite(selecting ownership: AgentOwnership, current: AgentExecutionMode) -> AgentExecutionMode? {
        switch ownership {
        case .astrid:
            return current == .api ? nil : .api
        case .off:
            return current == .off ? nil : .off
        case .user:
            return AgentOwnership(mode: current) == .user ? nil : .polling
        }
    }
}

extension AgentExecutionMode {
    var ownership: AgentOwnership { AgentOwnership(mode: self) }

    /// What the UI assumes for a mailbox the server has not stored a mode for.
    static let unset: AgentExecutionMode = .polling
}

// MARK: - The row's one button

/// What an agent row's button does (ADEV-1222): Connect opens the setup steps, Manage what is
/// already set up.
enum AgentRowAction: Equatable {
    case connect
    case manage

    /// The button to show, or nil for none: Off has nothing to set up, and when Astrid runs it
    /// without a key the row asks for the key itself.
    static func offered(ownership: AgentOwnership, connected: Bool) -> AgentRowAction? {
        switch ownership {
        case .off: return nil
        case .astrid: return connected ? .manage : nil
        case .user: return connected ? .manage : .connect
        }
    }

    var localizedLabel: String {
        switch self {
        case .connect: return NSLocalizedString("settings.agents_connections.connect", comment: "")
        case .manage: return NSLocalizedString("settings.agents_connections.manage", comment: "")
        }
    }
}

// MARK: - Links out to the web

/// The web resources native links to rather than re-transcribes. The connection recipes are
/// generated from lib/agent-skill/astrid-queue-skill.ts and evolve; the docs page and the
/// generated skill download are the one owner of that copy.
enum AgentHubLinks {
    private static func clean(_ origin: String) -> String {
        origin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// "Connect my coding agent" — the per-harness connect / install / schedule / test recipes.
    static func loopsGuide(origin: String) -> URL? {
        URL(string: "\(clean(origin))/docs/loops")
    }

    /// The generated ASTRID_WORKFLOW.md skill a harness follows to work the queue.
    static func workflowDownload(origin: String) -> URL? {
        URL(string: "\(clean(origin))/api/downloads/ASTRID_WORKFLOW.md")
    }

    /// The web Agents settings page — where the GitHub App install/manage flow lives (`/api/github/*`
    /// is non-v1 and web-only, so native deep-links instead of reimplementing it).
    static func webAgentSettings(origin: String) -> URL? {
        URL(string: "\(clean(origin))/settings/agents")
    }

    /// The web Connections page — the audit list of everything that can act as the account, with
    /// the developer console (hand-made OAuth apps, the API tester) folded underneath it. Native
    /// has the list itself (ConnectionsScreen); this is where the console lives.
    static func webConnections(origin: String) -> URL? {
        URL(string: "\(clean(origin))/settings/connections")
    }

    static let sdkPackage = URL(string: "https://www.npmjs.com/package/@gracefultools/astrid-sdk")!

    static let githubCopilotMCPDocs = URL(
        string: "https://docs.github.com/copilot/how-tos/copilot-on-github/customize-copilot/configure-mcp-servers"
    )!
}

// MARK: - Copilot cloud agent (GitHub.com) setup

/// The GitHub.com Copilot coding agent reaches Astrid over MCP with a user token. This produces
/// the same secret name and repository config as web components/github-copilot-mcp-setup.tsx,
/// so a user following either screen ends up with an identical repository setup.
enum CopilotCloudAgentSetup {
    static let tokenDescription = "GitHub Copilot cloud agent"

    /// `COPILOT_MCP_<WORDMARK>_TOKEN`, with anything outside [a-z0-9] folded to `_`.
    static func secretName(wordmark: String) -> String {
        let folded = wordmark.unicodeScalars.map { scalar -> String in
            let isAlphanumeric = (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
            return isAlphanumeric ? String(scalar).uppercased() : "_"
        }.joined()
        return "COPILOT_MCP_\(folded)_TOKEN"
    }

    /// The `mcpServers` JSON the user pastes into the repository's Copilot settings. Built with
    /// JSONSerialization rather than string interpolation so the wordmark and origin are escaped.
    static func mcpConfig(origin: String, wordmark: String) -> String {
        let cleanOrigin = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let server: [String: Any] = [
            "type": "http",
            "url": "\(cleanOrigin)/mcp",
            "headers": ["Authorization": "Bearer $\(secretName(wordmark: wordmark))"],
            "tools": ["*"],
        ]
        let root: [String: Any] = ["mcpServers": [wordmark.lowercased(): server]]
        guard let data = try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Custom Agent naming

/// The registration rule `POST /api/v1/custom-agents/register` enforces, checked client-side so
/// the sheet can explain a bad name before the round trip.
enum CustomAgentNaming {
    static let reservedNames: Set<String> = ["admin", "system", "test", "api", "support", "root", "openclaw"]

    private static let pattern = try! NSRegularExpression(pattern: "^[a-z0-9][a-z0-9._-]{0,30}[a-z0-9]$")

    static func isReserved(_ name: String) -> Bool {
        reservedNames.contains(name)
    }

    static func isValid(_ name: String) -> Bool {
        guard name.count >= 2, name.count <= 32, !isReserved(name) else { return false }
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        return pattern.firstMatch(in: name, range: range) != nil
    }
}

// MARK: - An agent of your own (ADEV-1382)

/// Which tools a person can have an agent of their own for. Core names them.
enum AgentKinds {
    private struct Question: Encodable {
        struct Agent: Encodable {
            let id = ""
            let ownerId = ""
            let kind: String
        }
        let kind = "personalAgentName"
        let agent: Agent
    }

    /// The kind of agent a row's mailbox is, or nil when core does not know the tool.
    static func kind(forMailbox mailbox: String) -> String? {
        let name = try? CoreRules.ask(Question(agent: .init(kind: mailbox)), as: UserAgent.Words.self)
        return name?.agent == nil ? nil : mailbox
    }
}

/// "Who can give it work", as core draws it: the title, the choices in order, and which one stands.
struct AgentWorkFrom: Decodable, Equatable {
    struct Choice: Decodable, Equatable, Identifiable {
        let value: String
        let titleKey: String
        let isSelected: Bool
        var id: String { value }
    }

    let titleKey: String
    let choices: [Choice]

    var selected: String? { choices.first(where: \.isSelected)?.value }

    private struct Question: Encodable {
        let kind = "personalAgentWorkFrom"
        let chosen: String?
        let scope: ListSettingsLayout.SettingsFor
    }

    /// `scope` only changes the words: "everyone on the list" or "everyone in the project".
    static func setting(chosen: String?, scope: ListSettingsLayout.SettingsFor = .list) -> AgentWorkFrom? {
        try? CoreRules.ask(Question(chosen: chosen, scope: scope), as: AgentWorkFrom.self)
    }
}

// MARK: - Errors

enum AgentHubErrors {
    /// Some agent-hub writes are session-only on the server (webhook configuration, MCP user
    /// tokens): a 401/403 there means "do this from a signed-in web session", not "try again".
    static func requiresWebSession(_ error: Error) -> Bool {
        // The same refusal, arriving through astrid-core (AITD-620).
        if let failure = error as? CoreFailure {
            return failure.kind == .unauthorized || failure.status == 401 || failure.status == 403
        }
        guard let apiError = error as? AstridAPIError else { return false }
        switch apiError {
        case .unauthorized: return true
        case .httpError(let status, _): return status == 401 || status == 403
        default: return false
        }
    }

    /// The server's `{ "error": "…" }` body when it sent one, else the error's own description.
    static func message(_ error: Error) -> String {
        if let failure = error as? CoreFailure {
            // A refusal's message is the server's body as it arrived; anything else is the core's
            // own sentence.
            return serverSentence(failure.message) ?? failure.message
        }
        if case .httpError(_, let body)? = error as? AstridAPIError, let sentence = serverSentence(body) {
            return sentence
        }
        return error.localizedDescription
    }

    private static func serverSentence(_ body: String) -> String? {
        if let data = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["error"] as? String {
            // A personal agent's refusal carries core's words for it, which the app has in the
            // reader's language (ADEV-1382).
            let reason = object["reason"] as? [String: Any]
            return UserAgent.Words(key: reason?["key"] as? String, owner: reason?["owner"] as? String).text ?? message
        }
        return nil
    }
}
