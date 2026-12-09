//  ListViewFilters.swift
//  Whether a list's view hides any of its tasks — the "filters are on" state, shared by the list
//  and the board (ADEV-702).
//
//  Since core ADEV-695 (CONTRACTS D76) the board follows the opened list's filters, so a board
//  with hidden cards would otherwise look complete. The header's settings button shows this
//  state in both modes. The board ignores the completion filter (Done and its window decide), so
//  `hidesTasksOnBoard` leaves it out; the list view counts it.

import Foundation

enum ListViewFilters {

    /// The filters both views apply: priority, due date, assignee, assigned-by, repeating and in
    /// lists. A missing value and each filter's "everything" value mean off.
    static func hidesTasksOnBoard(_ list: TaskList) -> Bool {
        isOn(list.filterPriority, off: "all")
            || isOn(list.filterDueDate, off: "all")
            || isOn(list.filterAssignee, off: "all")
            || isOn(list.filterAssignedBy, off: "all")
            || isOn(list.filterRepeating, off: "all")
            || isOn(list.filterInLists, off: "dont_filter")
    }

    /// The list view also hides by completion.
    static func hidesTasksInList(_ list: TaskList) -> Bool {
        hidesTasksOnBoard(list) || isOn(list.filterCompletion, off: "default")
    }

    /// Which applies to the view on screen.
    static func hidesTasks(_ list: TaskList, onBoard: Bool) -> Bool {
        onBoard ? hidesTasksOnBoard(list) : hidesTasksInList(list)
    }

    /// One "in lists" choice that names a list: the card must also be in it (core D76).
    struct InListChoice: Identifiable, Equatable {
        let listId: String
        let name: String
        var id: String { listId }
        /// The `filterInLists` value: `list:<id>`.
        var value: String { "list:\(listId)" }
    }

    /// The lists the "in lists" filter of `listId` can name, by name: real lists and labels the
    /// person has, never the list itself, a virtual (saved-filter) list or a board's status list.
    static func inListChoices(_ lists: [TaskList], for listId: String) -> [InListChoice] {
        lists
            .filter { $0.id != listId && $0.isVirtual != true && $0.listType != "status" && !$0.id.hasPrefix("virtual:") }
            .map { InListChoice(listId: $0.id, name: $0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func isOn(_ value: String?, off: String) -> Bool {
        guard let value, !value.isEmpty else { return false }
        return value != off
    }
}
