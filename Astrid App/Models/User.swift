import Foundation

// Marked `nonisolated` so its Codable conformance is usable from nonisolated contexts —
// notably where astrid-core's answers are decoded, off the main actor (AITD-320). The struct
// holds only value-type fields, so it is inherently thread-safe.
nonisolated struct User: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let email: String? // Optional: admins in public lists API may not include email
    var name: String?
    var image: String?
    var createdAt: Date?
    var defaultDueTime: String? // HH:MM format
    var isPending: Bool?
    var isAIAgent: Bool?
    var aiAgentType: String?
    /// Whether an agent has a connection, as the user search answers it (ADEV-1123). Nil for
    /// people, and for records that do not say. Who can be picked is the core's answer
    /// (`AssigneeAnswer.Option.isAssignable`), not a reading of this.
    var isConnected: Bool?
    /// Whose personal agent this is, on records the user search answered (ADEV-1382).
    var agent: UserAgent?

    enum CodingKeys: String, CodingKey {
        case id, email, name, image, createdAt, defaultDueTime
        case isPending, isAIAgent, aiAgentType, isConnected, agent
    }

    /// A personal agent goes by core's name for it, in the reader's language.
    var displayName: String {
        agent?.name?.text ?? name ?? email ?? "Unknown User"
    }

    var initials: String {
        if let name = name {
            let components = name.split(separator: " ")
            if components.count >= 2 {
                return String(components[0].prefix(1) + components[1].prefix(1)).uppercased()
            } else {
                return String(name.prefix(2)).uppercased()
            }
        }
        // A single neutral glyph, not "??" — two question marks read as an error, and this is
        // simply a person (or agent) we have an id for and nothing else yet (42013da7).
        return email.map { String($0.prefix(2)).uppercased() } ?? "•"
    }

    /// Returns the avatar URL - AI agents have their logos stored in the image field
    var avatarURL: String? {
        return image
    }

    /// Local asset image name for AI agent brand icon, if available
    var agentBrandImageAsset: String? {
        guard isAIAgent == true else { return nil }
        return User.brandImageAsset(forAgentSlug: agent?.kind)
            ?? User.brandImageAsset(forAgentSlug: aiAgentType)
            ?? User.brandImageAsset(forAgentSlug: agentMailbox)
    }

    /// The local part of an agent identity address — `muse@astrid.cc` -> `muse`.
    ///
    /// This is the key web itself brands off (`lib/brand/agent-emails.ts`, and the `AGENT_ICONS`
    /// table behind `/api/v1/agent-icon/<slug>`), and it is the vocabulary `brandImageAsset`
    /// already speaks. `aiAgentType` is NOT: a locally polled harness arrives as the generic
    /// `local_harness_agent`, shared by Muse and Codex alike, so it can never name one mark
    /// (AITD-428 — Muse drew a placeholder in the list-settings picker on both platforms for
    /// exactly this reason). Scoped to `isAIAgent` rows, so a person whose address happens to
    /// look like an agent's never picks up a brand mark.
    var agentMailbox: String? {
        guard isAIAgent == true, let email, let at = email.firstIndex(of: "@") else { return nil }
        let mailbox = email[email.startIndex..<at].lowercased()
        return mailbox.isEmpty ? nil : mailbox
    }

    /// The one slug → bundled brand mark table. `aiAgentType` and the last path component of an
    /// `/api/v1/agent-icon/<slug>` URL speak the same vocabulary, so `AgentAvatarAsset` resolves
    /// through here too rather than keeping a second, shorter copy of the list (AITD-424 — the
    /// copy it kept knew only Copilot, so every other agent's avatar drew blank).
    static func brandImageAsset(forAgentSlug slug: String?) -> String? {
        switch slug {
        case "claude", "claude_agent": return "ai-claude"
        // Codex wears OpenAI's mark, as in web's `HARNESS_AGENTS` (ADEV-1138).
        case "openai", "openai_agent", "codex", "codex_agent": return "ai-openai"
        case "gemini", "gemini_agent": return "ai-gemini"
        case "copilot", "copilot_agent": return "ai-copilot"
        case "muse", "muse_agent": return "ai-muse"
        case "openclaw", "astrid": return "ai-openclaw"
        default: return nil
        }
    }
}
