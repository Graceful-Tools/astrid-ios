//  TaskAttention.swift
//  Stuck task escalation (astrid-web docs/specs/STUCK_TASK_ESCALATION.md).
//
//  The server moves a task that keeps failing to the Inbox, assigns it to the board's escalation
//  target and says why in `attentionReason`. This is the line a card draws for it. That these cards
//  come first in the Inbox is the core's answer (`float_attention_first`, ADEV-513); the decision
//  to escalate is the server's. Nothing here moves a task. Shared by the iOS and Mac boards.

import Foundation

nonisolated enum TaskAttention {
    /// Why the server put a task in front of a person. An unknown reason draws nothing, so a
    /// newer server's reasons are safe on this build.
    enum Reason: String, Sendable {
        case agentStalled = "agent_stalled"
        case agentWakeCapped = "agent_wake_capped"
        /// An agent handed the task back to a person with a question (web ADEV-505, ADEV-516).
        case agentQuestion = "agent_question"

        /// A question waiting on the assignee, drawn as a badge on the card (ADEV-538) rather than
        /// a line under it. Escalations are not questions: they keep their line.
        var isQuestion: Bool { self == .agentQuestion }

        /// The `Localizable.strings` key of the card's line; `%@` is how long ago. Nil for a
        /// question, which draws `badge(for:)` instead.
        var copyKey: String? {
            switch self {
            case .agentStalled: return "board.card.attention_agent_stalled"
            case .agentWakeCapped: return "board.card.attention_agent_wake_capped"
            case .agentQuestion: return nil
            }
        }
    }

    /// The card's badge, "New question", or nil (ADEV-538). Deliberately says neither who asked
    /// nor who it is for: the assignee shows who it is for, the comments who asked.
    static func badge(for task: Task) -> String? {
        guard let reason = reason(of: task), reason.isQuestion else { return nil }
        return NSLocalizedString("board.card.new_question", comment: "")
    }

    /// The reason a card shows, or nil. Answers only for an open Inbox card (no status, not
    /// completed): the server clears the fields when a task leaves the Inbox, and this guard
    /// means a stale copy still draws nothing.
    static func reason(of task: Task) -> Reason? {
        guard !task.completed, task.statusRole == nil, let raw = task.attentionReason else { return nil }
        return Reason(rawValue: raw)
    }

    /// The card's line, e.g. "Agent stopped without finishing · 3 hr. ago"; nil when the card
    /// carries no attention or carries a question (that is the badge).
    static func line(for task: Task, now: Date = Date()) -> String? {
        guard let key = reason(of: task)?.copyKey else { return nil }
        let copy = NSLocalizedString(key, comment: "")
        guard let since = task.attentionAt else {
            return copy.replacingOccurrences(of: " · %@", with: "")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return String(format: copy, formatter.localizedString(for: min(since, now), relativeTo: now))
    }
}
