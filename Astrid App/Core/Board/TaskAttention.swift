//  TaskAttention.swift
//  Stuck task escalation (astrid-web docs/specs/STUCK_TASK_ESCALATION.md).
//
//  The server moves a task that keeps failing to the Inbox, assigns it to the board's escalation
//  target and says why in `attentionReason`. This is what a board does with that: which cards
//  carry it, that they come first in the Inbox, and the line a card draws. The decision to
//  escalate is the server's; nothing here moves a task. Mirrors astrid-web `lib/task-attention.ts`.
//  Shared by the iOS and Mac boards.

import Foundation

nonisolated enum TaskAttention {
    /// Why the server put a task in front of a person. An unknown reason draws nothing, so a
    /// newer server's reasons are safe on this build.
    enum Reason: String, Sendable {
        case agentStalled = "agent_stalled"
        case agentWakeCapped = "agent_wake_capped"

        /// The `Localizable.strings` key of the card's line; `%@` is how long ago.
        var copyKey: String {
            switch self {
            case .agentStalled: return "board.card.attention_agent_stalled"
            case .agentWakeCapped: return "board.card.attention_agent_wake_capped"
            }
        }
    }

    /// The reason a card shows, or nil. Answers only for an open Inbox card (no status, not
    /// completed): the server clears the fields when a task leaves the Inbox, and this guard
    /// means a stale copy still draws nothing.
    static func reason(of task: Task) -> Reason? {
        guard !task.completed, task.statusRole == nil, let raw = task.attentionReason else { return nil }
        return Reason(rawValue: raw)
    }

    /// Inbox cards the server escalated come first, newest first; the rest keep their order.
    static func floatFirst(_ tasks: [Task]) -> [Task] {
        let flagged = tasks.filter { reason(of: $0) != nil }
        guard !flagged.isEmpty else { return tasks }
        let newestFirst = flagged.sorted { ($0.attentionAt ?? .distantPast) > ($1.attentionAt ?? .distantPast) }
        return newestFirst + tasks.filter { reason(of: $0) == nil }
    }

    /// The card's line, e.g. "Agent stopped without finishing · 3 hr. ago"; nil when the card
    /// carries no attention.
    static func line(for task: Task, now: Date = Date()) -> String? {
        guard let reason = reason(of: task) else { return nil }
        let copy = NSLocalizedString(reason.copyKey, comment: "")
        guard let since = task.attentionAt else {
            return copy.replacingOccurrences(of: " · %@", with: "")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return String(format: copy, formatter.localizedString(for: min(since, now), relativeTo: now))
    }
}
