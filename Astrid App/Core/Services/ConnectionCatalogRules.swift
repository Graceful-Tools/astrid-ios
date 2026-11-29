import AstridCore
import Foundation

/// What the Connect and Add flows read from core's connection catalog (iOS ADEV-467). The entries,
/// their steps and their snippets are core's (`CoreRules.connectionCatalog`); this only picks
/// among them and fills a snippet's `{origin}` and `{mailbox}`, as web's
/// `lib/connections/catalog.ts` does. A client does not write its own steps (design spec).
enum ConnectionCatalogRules {
    /// This brand's catalog. It depends only on the brand, so it is asked once.
    static func catalog() -> [ConnectionCatalogEntry] { cached }

    private static let cached = CoreRules.connectionCatalog(app: Brand.appName,
                                                            agentDomain: Brand.agentEmailDomain)

    /// Whether the deployment offers an entry. An entry with no switch is always offered; an
    /// unknown switch counts as on, the same "missing means offered" rule the capabilities use.
    static func isOffered(_ entry: ConnectionCatalogEntry, integrations: ServerCapabilities.Integrations) -> Bool {
        switch entry.capability {
        case nil: return true
        case "integrationMcp": return integrations.mcp
        case "integrationCustomAgents": return integrations.customAgents
        case "integrationChatGptActions": return integrations.chatgptActions
        default: return true
        }
    }

    /// The Add list for a section: one direction, offered here, matching the search in name or
    /// description. `somethingElse` picks the entries behind "Something else" instead of the
    /// main list, which never shows them.
    static func addList(_ catalog: [ConnectionCatalogEntry], inbound: Bool, query: String,
                        somethingElse: Bool = false,
                        integrations: ServerCapabilities.Integrations) -> [ConnectionCatalogEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.filter { entry in
            entry.isInbound == inbound
                && entry.isUnderSomethingElse == somethingElse
                && isOffered(entry, integrations: integrations)
                && (needle.isEmpty
                    || entry.name.lowercased().contains(needle)
                    || entry.description.lowercased().contains(needle))
        }
    }

    /// The tool an agent row's "I run it" connects: the signed-in harness that works as the row's
    /// queue mailbox (Claude Code for Claude, Codex for codex@, ...). Nil when the catalog has none.
    static func harnessEntry(forMailbox mailbox: String, in catalog: [ConnectionCatalogEntry],
                             integrations: ServerCapabilities.Integrations) -> ConnectionCatalogEntry? {
        catalog.first { entry in
            entry.isInbound && entry.method == "sign-in" && entry.loopTab != nil
                && entry.worksAs.agents.contains(mailbox)
                && isOffered(entry, integrations: integrations)
        }
    }

    /// The provider key an agent row's "Astrid runs it" needs, by the row's service.
    static func providerEntry(forService service: String,
                              in catalog: [ConnectionCatalogEntry]) -> ConnectionCatalogEntry? {
        catalog.first { $0.method == "provider-key" && $0.service == service }
    }

    /// The agents an entry can work as. `custom` is "an agent you build", not a mailbox.
    static func agentMailboxes(_ entry: ConnectionCatalogEntry) -> [String] {
        entry.worksAs.agents.filter { $0 != "custom" }
    }

    /// Whether Add asks "works as you, or as an agent?" before the steps.
    static func asksWorksAs(_ entry: ConnectionCatalogEntry) -> Bool {
        entry.isInbound && entry.worksAs.user && !agentMailboxes(entry).isEmpty
    }

    /// The text to copy for an entry, or nil when it has none. `mailbox` is the agent it works
    /// as; a template with no agent chosen uses the entry's first agent, else `claude`, as web does.
    static func snippet(_ entry: ConnectionCatalogEntry, origin: String, mailbox: String?) -> String? {
        guard let snippet = entry.snippet else { return nil }
        let origin = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let mailbox = mailbox ?? agentMailboxes(entry).first ?? "claude"
        switch snippet.kind {
        case "loopConnect":
            return snippet.harness.flatMap { connectCommand(harness: $0, origin: origin) }
        case "mcpUrl":
            return mcpURL(origin: origin)
        case "template":
            return snippet.text?
                .replacingOccurrences(of: "{origin}", with: origin)
                .replacingOccurrences(of: "{mailbox}", with: mailbox)
        case "literal":
            return snippet.text
        default:
            return nil
        }
    }

    static func mcpURL(origin: String) -> String { "\(origin)/mcp" }

    /// The command that registers the remote MCP server and starts its sign-in, per harness.
    /// Mirrors astrid-web `lib/agent-skill/loop-recipes.ts` `loopConnectCommand`.
    static func connectCommand(harness: String, origin: String) -> String? {
        let name = Brand.wordmark.lowercased()
        let url = mcpURL(origin: origin)
        switch harness {
        case "claude-code": return "claude mcp add --transport http \(name) \(url)"
        case "copilot": return "copilot mcp add --transport http \(name) \(url)"
        case "codex": return "codex mcp add \(name) --url \(url)\ncodex mcp login \(name)"
        case "muse": return "muse mcp add \(name) --url \(url)\nmuse mcp login \(name)"
        default: return nil
        }
    }
}
