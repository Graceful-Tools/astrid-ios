import Foundation

/// Whose personal agent a user is ("Jon's Claude"), and whether the reader may give it work, as
/// the user search answers it (ADEV-1382). People, and the shared agents, have none. The rules are
/// astrid-core's `personal_agents`; nothing here decides.
nonisolated struct UserAgent: Codable, Equatable, Hashable, Sendable {
    struct Owner: Codable, Equatable, Hashable, Sendable {
        let id: String?
        let name: String?
    }

    /// Core's words: a name its owner chose, or a shared string's key with what goes in it.
    struct Words: Codable, Equatable, Hashable, Sendable {
        var chosen: String?
        var code: String?
        var key: String?
        var owner: String?
        var agent: String?

        /// The words in the reader's language; nil when there are none, or when this version of the
        /// app does not have the string.
        var text: String? {
            if let chosen, !chosen.isEmpty { return chosen }
            guard let key else { return nil }
            let format = NSLocalizedString(key, comment: "")
            guard format != key else { return nil }
            // Core's strings name the owner first and then the agent, and only what they need.
            return String(format: format, arguments: [owner, agent].compactMap { $0 })
        }
    }

    /// `claude`, `copilot`, `codex`, `gemini`, `muse` or `custom`: whose icon it wears.
    var kind: String?
    var owner: Owner?
    var name: Words?
    var isMine: Bool?
    var canAssign: Bool?
    /// Why the reader cannot give it work.
    var reason: Words?
}
