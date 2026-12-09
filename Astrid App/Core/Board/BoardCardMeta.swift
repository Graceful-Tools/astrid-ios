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
        /// A Done card's completed date (`CompletedOnLabel.text`), drawn as the "✓ on Dec 9" pill.
        case completedOn(String)
        case question(String)
        /// A Doing card an agent is on: "In progress · 14m" (ADEV-723, `TaskWorkingLine`).
        case working(TaskWorkingLine.Line)
        /// Why the server escalated the card (`TaskAttention.line`).
        case attention(String)
        case due
    }

    /// The task id, then the completed pill, the question pill (`TaskAttention.badge`), the
    /// working note, the escalation note and the due date: each only when the card has one.
    /// `showsDue` is the caller's, since a public list's card hides its date. `viewerId` is the
    /// signed-in user, so the pill can say "Waiting on you" (ADEV-671).
    ///
    /// Every status note is an item here, so it shares the row with the id and wraps only when the
    /// row is full. Jon, 2026-12-09: "there should never be any status notes below cards!" (ADEV-743),
    /// and the completed date "should be in-line if there is room" (ADEV-744).
    static func items(for task: Task, showsDue: Bool = true, viewerId: String? = nil, now: Date = Date()) -> [Item] {
        var items: [Item] = []
        if let identifier = TaskIdentifiers.boardCardLabel(for: task) { items.append(.identifier(identifier)) }
        if let completedOn = CompletedOnLabel.text(for: task, now: now) { items.append(.completedOn(completedOn)) }
        if let question = TaskAttention.badge(for: task, viewerId: viewerId, now: now) { items.append(.question(question)) }
        if let working = TaskWorkingLine.line(for: task, now: now) { items.append(.working(working)) }
        if let attention = TaskAttention.line(for: task, now: now) { items.append(.attention(attention)) }
        if showsDue, task.dueDateTime != nil { items.append(.due) }
        return items
    }
}
