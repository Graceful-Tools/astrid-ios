//  TaskAttention.swift
//  Stuck task escalation (astrid-web docs/specs/STUCK_TASK_ESCALATION.md).
//
//  The server moves a task that keeps failing to the Inbox, assigns it to the board's escalation
//  target and says why in `attentionReason`. This is the line a card draws for it. That these cards
//  come first in the Inbox is the core's answer (`float_attention_first`, ADEV-513); the decision
//  to escalate is the server's. Nothing here moves a task. Shared by the iOS and Mac boards.

import AstridCore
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

    /// The card's badge, or nil (ADEV-538). Everyone sees "New question", which says neither who
    /// asked nor who it is for. The person it waits on (`viewerId` is one of the card's assignees)
    /// reads "Waiting on you · 3 hr. ago" instead (ADEV-671; web ADEV-647). `viewerId` is the
    /// caller's, since the signed-in user is the main actor's.
    static func badge(for task: Task, viewerId: String? = nil, now: Date = Date()) -> String? {
        guard let reason = reason(of: task), reason.isQuestion else { return nil }
        guard let viewerId, AssigneeResolver.assigneeIds(of: task).contains(viewerId) else {
            return NSLocalizedString("board.card.new_question", comment: "")
        }
        return withAge(NSLocalizedString("board.card.waiting_on_you", comment: ""), since: task.attentionAt, now: now)
    }

    private struct Request: Encodable {
        let kind = "taskAttention"
        let task: BoardRuleTask
    }

    private struct Answer: Decodable {
        let reason: String
    }

    /// The reason a card shows, or nil — core's `taskAttention` rule (ADEV-955). It answers only
    /// for an open card in a lane that asks for a person: the Inbox, and Ready for an agent's
    /// handover (ADEV-671; core `asks_in_lane`, ADEV-648). The server clears the fields when a task
    /// moves on, and that guard means a stale copy still draws nothing.
    static func reason(of task: Task) -> Reason? {
        // Nothing to ask about: most cards, and they draw often.
        guard task.attentionReason != nil else { return nil }
        // `try?` flattens: nil is both "none" and a core that could not answer.
        guard let answer = try? CoreRules.ask(Request(task: BoardRuleTask(task)), as: Answer?.self)
        else { return nil }
        return Reason(rawValue: answer.reason)
    }

    /// `copy` with its `%@` filled by how long ago `since` was, or its " · %@" dropped when there
    /// is no time.
    private static func withAge(_ copy: String, since: Date?, now: Date) -> String {
        guard let since else { return copy.replacingOccurrences(of: " · %@", with: "") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return String(format: copy, formatter.localizedString(for: min(since, now), relativeTo: now))
    }

    /// The card's line, e.g. "Agent stopped without finishing · 3 hr. ago"; nil when the card
    /// carries no attention or carries a question (that is the badge).
    static func line(for task: Task, now: Date = Date()) -> String? {
        guard let key = reason(of: task)?.copyKey else { return nil }
        return withAge(NSLocalizedString(key, comment: ""), since: task.attentionAt, now: now)
    }
}
