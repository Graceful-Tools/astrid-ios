import Foundation

/// The connection catalog (core ADEV-441, `agent_connections::catalog`): one entry per tool or
/// service a person can connect, in the order the pickers show them. Steps and snippets are data;
/// each app renders them (iOS ADEV-467). The brand's app name and agent domain are filled by core;
/// `{origin}` and `{mailbox}` in a template are filled by the app.
public struct ConnectionCatalogEntry: Decodable, Equatable, Identifiable, Sendable {
    public struct WorksAs: Decodable, Equatable, Sendable {
        /// Agent mailboxes it can work as. `custom` stands for "an agent you build", not a mailbox.
        public let agents: [String]
        /// Whether it can work as the person themself.
        public let user: Bool
    }

    public struct Step: Decodable, Equatable, Sendable {
        /// `do`, or `test` for the last step.
        public let kind: String
        public let text: String

        public var isTest: Bool { kind == "test" }
    }

    public struct Snippet: Decodable, Equatable, Sendable {
        /// `loopConnect`, `mcpUrl`, `template` or `literal`.
        public let kind: String
        /// For `loopConnect`: which harness's connect command.
        public let harness: String?
        /// For `template` and `literal`.
        public let text: String?
    }

    public struct Credential: Decodable, Equatable, Sendable {
        /// `oauth-client`.
        public let kind: String
        /// The client preset an access key is made with (`githubActions`, `webhookServer`).
        public let preset: String?
    }

    public let id: String
    public let name: String
    public let description: String
    /// `inbound`: the tool can access the app. `outbound`: the app can access the tool.
    public let direction: String
    /// `sign-in`, `access-key`, `provider-key` or `authorize`.
    public let method: String
    public let worksAs: WorksAs
    public let steps: [Step]
    public let snippet: Snippet?
    /// A brand capability switch that gates the entry.
    public let capability: String?
    public let credential: Credential?
    /// For a provider key: the service it is stored under.
    public let service: String?
    public let keyPlaceholder: String?
    public let keyDocsUrl: String?
    /// Shown under "Something else" rather than in the main list.
    public let somethingElse: Bool?
    public let loopTab: String?

    public var isInbound: Bool { direction == "inbound" }
    public var isUnderSomethingElse: Bool { somethingElse == true }
}

extension CoreRules {
    /// The catalog for this brand. Empty only when the core could not answer.
    public static func connectionCatalog(app: String, agentDomain: String) -> [ConnectionCatalogEntry] {
        (try? ask(ConnectionCatalogRequest(app: app, agentDomain: agentDomain),
                  as: [ConnectionCatalogEntry].self)) ?? []
    }
}

private struct ConnectionCatalogRequest: Encodable {
    let kind = "connectionCatalog"
    let app: String
    let agentDomain: String
}
