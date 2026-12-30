//  MacAddTaskBar.swift
//  Astrid for Mac — pure rule for the floating Add-task bar (Task bf998f4e).

#if os(macOS)
import AstridCore
import Foundation

enum MacAddTaskBar {
    /// The quick-add bar shows for a real list AND for My Tasks, matching iOS: adding from
    /// My Tasks creates a task with NO list (unless the text names one with #list), which still
    /// lands in My Tasks because it starts assigned to its creator and that view shows my tasks.
    ///
    /// Search is not a list — there is nothing to add into — and a saved-filter list owns no real
    /// tasks either, so both stay hidden.
    ///
    /// `mayAdd` is the core composer's gate for the list (`mayAdd(to:)`, ADEV-962): a list this
    /// person may not add to has no bar, as on iOS. The Mac drew it on every real list before.
    static func isVisible(isVirtualSelection: Bool, hasSelection: Bool, isMyTasks: Bool = false,
                          mayAdd: Bool = true) -> Bool {
        guard hasSelection, mayAdd else { return false }
        return isMyTasks || !isVirtualSelection
    }

    /// The list the column is showing: one of yours, else a public list being browsed (ADEV-1535),
    /// which the gate used to see as no list at all and so let anyone add to. Nil on My Tasks.
    static func openList(_ id: String?, lists: [TaskList], publicLists: [TaskList]) -> TaskList? {
        lists.first { $0.id == id } ?? publicLists.first { $0.id == id }
    }

    /// The composer's gate for the list column's selection (ADEV-962), asked as iOS's list page
    /// asks it: nil (My Tasks) always adds. A board column's bar and a project's ask it too, with
    /// the List row's lists when there is one (any of them takes the task).
    @MainActor static func mayAdd(to list: TaskList?, choosingFrom lists: [TaskList] = []) -> Bool {
        ComposerRule.viewerMayAdd(on: list, choosingFrom: lists)
    }

    /// The same gate for a given person and deployment (the testable half).
    static func mayAdd(to list: TaskList?, choosingFrom lists: [TaskList], currentUserId: String?,
                       feedbackListId: String?) -> Bool {
        ComposerRule.mayAdd(on: list, choosingFrom: lists, currentUserId: currentUserId,
                            feedbackListId: feedbackListId)
    }

    /// Where an add bar is, for the core's composer model (ADEV-957): a board column, a project
    /// (it was handed the project's lists), or a list.
    static func surface(inColumn: Bool, hasListChoices: Bool) -> ComposerRule.Surface {
        switch (inColumn, hasListChoices) {
        case (true, false): return .boardColumn
        case (true, true): return .projectBoardColumn
        case (false, true): return .project
        case (false, false): return .list
        }
    }

    /// Whether ⊕ opens the task it added (ADEV-962): the core composer's `afterCreate`, as iOS's
    /// plus has asked since ADEV-957 — a list opens it, a board column and a project stay for the
    /// next. Return never opens, on either platform.
    static func plusOpensTask(_ composer: ComposerRule.Composer?, on surface: ComposerRule.Surface) -> Bool {
        composer?.opensNewTask ?? (surface == .list)
    }

    /// Whether the quick-add field should take the caret. (Task b71850e6)
    ///
    /// The view had a `@FocusState` bound to the field that nothing ever set, so the only way to
    /// get a cursor was to click directly into it — "add task didn't always have a cursor
    /// prompt". When focus is taken is a rule rather than a gesture, so it lives here with
    /// `isVisible` where it can be asserted.
    ///
    /// Search is the exception that matters: grabbing the caret while someone is typing a query
    /// would be worse than never focusing at all.
    static func shouldTakeFocus(isVisible: Bool, isSearchActive: Bool) -> Bool {
        isVisible && !isSearchActive
    }

    /// The caret stays in the field after a task is added, so several can be typed in a row
    /// without clicking back in each time.
    static let retainsFocusAfterCommit = true

    /// Where the bar sits in the list column. (AITD-300)
    ///
    /// It was the last thing in the column, under every row — the iPhone placement, where the
    /// keyboard rises from the bottom. On a desktop the place you add is the top: it is where the
    /// eye starts, and a new task appears next to where you typed it rather than a scroll away.
    /// The board keeps its own affordances (per-column inline "+ Add task"); this rule is the
    /// list's.
    enum Placement { case top, bottom }
    static let placement: Placement = .top
}
#endif
