import AstridCore
import Foundation

/// "Hand back": the quick way to return a task to whoever asked you something on it (ADEV-360).
///
/// Jon's report: answering a question in a task's comments left the task assigned to him, so the
/// agent (or person) who asked never got it back without a trip to the assignee picker. This rule
/// says when the comment area offers the one-tap way back, and to whom; the views only draw it.
///
/// - Offered only on an open task assigned to YOU — handing back something that isn't yours is
///   reassignment, which the assignee picker already does.
/// - The asker is the author of the newest comment written by someone else. System lines (no
///   author) and your own replies are skipped, so it still points at the asker after you answer.
/// - An agent goes back in **Ready**: an agent's queue is Ready tasks assigned to it, so assigning
///   without Ready would hand it back to an agent that never looks. A person keeps whatever column
///   the task is in.
enum ReplyHandBack {

    /// Who the task goes back to.
    struct Target: Equatable {
        let userId: String
        let name: String
        let isAgent: Bool

        /// The board state the hand-back writes: Ready for an agent, unchanged (nil) for a person.
        var statusRole: String? { isAgent ? "ready" : nil }
    }

    /// - `assignedBy`/`assignedAt`: who gave the task its current assignee and when (the server's
    ///   `TaskEvent` trail, ADEV-393). An agent that assigns you a task without a word is still
    ///   the one to hand it back to.
    ///
    /// The rule itself lives in astrid-core (`astrid_rules::reply_hand_back`, ADEV-399), shared
    /// with web through the fixture `hand-back.json`; this only resolves display names and asks.
    static func target(assigneeId: String?, currentUserId: String?, completed: Bool,
                       comments: [Comment], assignedBy: User? = nil, assignedAt: Date? = nil) -> Target? {
        // Not yours, or done: nothing to ask.
        guard !completed, let me = currentUserId, !me.isEmpty, assigneeId == me else { return nil }
        let request = CoreRequest(
            assigneeId: assigneeId, currentUserId: me, completed: completed,
            comments: comments.map {
                CoreComment(authorId: $0.authorId, authorName: $0.author?.displayName ?? $0.authorDisplayName,
                            authorIsAgent: $0.author?.isAIAgent == true, content: $0.content,
                            createdAt: $0.createdAt)
            },
            assignedBy: assignedBy.map {
                CoreAssigner(id: $0.id, name: $0.displayName, isAIAgent: $0.isAIAgent == true)
            },
            assignedAt: assignedAt)
        do {
            guard let answer = try CoreRules.ask(request, as: CoreTarget?.self) else { return nil }
            return Target(userId: answer.userId, name: answer.name, isAgent: answer.isAgent)
        } catch {
            // The core answers every well-formed request; offering no button is the safe miss.
            AppLog.debug("⚠️ [ReplyHandBack] astrid-core refused replyHandBack: \(error)")
            return nil
        }
    }

    private struct CoreRequest: Encodable {
        let kind = "replyHandBack"
        let assigneeId: String?
        let currentUserId: String
        let completed: Bool
        let comments: [CoreComment]
        let assignedBy: CoreAssigner?
        let assignedAt: Date?
    }

    private struct CoreComment: Encodable {
        let authorId: String?
        let authorName: String?
        let authorIsAgent: Bool
        let content: String
        let createdAt: Date?
    }

    private struct CoreAssigner: Encodable {
        let id: String
        let name: String
        let isAIAgent: Bool
    }

    private struct CoreTarget: Decodable {
        let userId: String
        let name: String
        let isAgent: Bool
    }

    /// The words on the one blue button (Jon: "like Gmail's Send & Archive"): what a tap does,
    /// given whether something is typed. A person keeps the column, so their button never says Ready.
    static func titleKey(for target: Target, hasReply: Bool) -> String {
        switch (hasReply, target.isAgent) {
        case (true, true): return "comments.reply_reassign_ready"
        case (false, true): return "comments.reassign_ready"
        case (true, false): return "comments.reply_reassign"
        case (false, false): return "comments.reassign"
        }
    }

    /// One tap: the reply first, then the hand-back, so whoever gets the task finds the answer
    /// already there when it lands in their queue. Nothing typed is a plain hand-back. A reply
    /// that fails stops it: the task never goes back without the answer it was waiting for.
    @MainActor
    static func replyThenHandBack(_ target: Target, reply: (() async throws -> Void)?,
                                  handBack: (Target) async throws -> Void) async throws {
        if let reply { try await reply() }
        try await handBack(target)
    }

    /// The task, reassigned to `target` — one edit through the service layer, so it journals and
    /// goes out offline like any other.
    @MainActor
    @discardableResult
    static func perform(_ target: Target, taskId: String,
                        service: TaskService = .shared) async throws -> Task {
        try await service.updateTask(taskId: taskId, assigneeId: target.userId,
                                     statusRole: target.statusRole)
    }
}
