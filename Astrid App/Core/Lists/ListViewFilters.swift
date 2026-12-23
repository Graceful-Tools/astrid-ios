//  ListViewFilters.swift
//  Whether a list's view hides any of its tasks — the "filters are on" state, shared by the list
//  and the board (ADEV-702).
//
//  Since core ADEV-695 (CONTRACTS D76) the board follows the opened list's filters, so a board
//  with hidden cards would otherwise look complete. The header's settings button tells VoiceOver
//  in both modes; it looks the same either way (ADEV-1165). The board ignores the completion filter (Done and its window decide), so
//  `hidesTasksOnBoard` leaves it out; the list view counts it.

import Foundation

enum ListViewFilters {

    /// The filters both views apply: priority, due date, assignee, assigned-by, repeating, in
    /// lists and board state (ADEV-993: the core hides those states' cards on the board too). A
    /// missing value and each filter's "everything" value mean off.
    static func hidesTasksOnBoard(_ list: TaskList) -> Bool {
        isOn(list.filterPriority, off: "all")
            || isOn(list.filterDueDate, off: "all")
            || isOn(list.filterAssignee, off: "all")
            || isOn(list.filterAssignedBy, off: "all")
            || isOn(list.filterRepeating, off: "all")
            || isOn(list.filterInLists, off: "dont_filter")
            || !ListStatusFilter.hidden(in: list).isEmpty
    }

    /// The list view also hides by completion.
    static func hidesTasksInList(_ list: TaskList) -> Bool {
        hidesTasksOnBoard(list) || isOn(list.filterCompletion, off: "default")
    }

    /// Which applies to the view on screen.
    static func hidesTasks(_ list: TaskList, onBoard: Bool) -> Bool {
        onBoard ? hidesTasksOnBoard(list) : hidesTasksInList(list)
    }

    /// My Tasks hides tasks (ADEV-740): a priority subset (all four is everything), a due date, an
    /// assignee or a completion filter. The sort hides nothing.
    static func hidesTasks(_ prefs: MyTasksPreferences) -> Bool {
        let priorities = Set(prefs.filterPriority ?? [])
        return (!priorities.isEmpty && priorities != [0, 1, 2, 3])
            || isOn(prefs.filterDueDate, off: "all")
            || !(prefs.filterAssignee ?? []).isEmpty
            || isOn(prefs.filterCompletion, off: "default")
    }

    /// The list settings button's glyph, on iOS and the Mac: always the gear, as a list, a board
    /// and messages, in the theme's text colour (ADEV-1165). Filters that hide tasks neither swap
    /// nor tint it: "hide completed" counts only on the list, so either changed with the view.
    /// `check:contracts` (`settings-gear-one-colour`) holds the colour.
    static let settingsSymbol = "gearshape"

    /// The header button's accessibility value: "Filtered" (core key `filter.button.active`, as
    /// Windows ADEV-704 and Android ADEV-739 say it) while filters are on, nothing otherwise.
    static func accessibilityValue(filtered: Bool) -> String {
        filtered ? NSLocalizedString("filter.button.active", comment: "Header filter button is narrowing the view") : ""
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
