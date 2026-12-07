import Foundation

/// What a board card's bottom row shows, in order (ADEV-550). iOS (`TaskRowView` on a board card)
/// and Mac (`MacBoardView`) both draw from this, so the two cards cannot order it differently.
///
/// Jon, 2026-12-05: the "New question" pill goes "to right of task id in bottom of card in the
/// space reserved for list names, dates, task ids. Not top of card." The list chips follow the
/// date on iOS; the Mac card draws none, so they are not part of this order.
enum BoardCardMeta {
    enum Item: Equatable {
        case identifier(String)
        case question(String)
        case due
    }

    /// The task id, then the pill (`TaskAttention.badge`), then the due date: each only when the
    /// card has one. `showsDue` is the caller's, since a public list's card hides its date.
    /// `viewerId` is the signed-in user, so the pill can say "Waiting on you" (ADEV-671).
    static func items(for task: Task, showsDue: Bool = true, viewerId: String? = nil, now: Date = Date()) -> [Item] {
        var items: [Item] = []
        if let identifier = TaskIdentifiers.boardCardLabel(for: task) { items.append(.identifier(identifier)) }
        if let question = TaskAttention.badge(for: task, viewerId: viewerId, now: now) { items.append(.question(question)) }
        if showsDue, task.dueDateTime != nil { items.append(.due) }
        return items
    }
}
