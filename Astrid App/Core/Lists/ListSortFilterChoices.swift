//  ListSortFilterChoices.swift
//  Astrid — the choices a list's Sort & Filters sheet offers, iOS and Mac alike (ADEV-1048,
//  core ADEV-1053 / CONTRACTS D81).
//
//  What each picker offers is astrid-core's `listFilterOptions` answer: the values, their order and
//  the keys that name them, Recently completed among the sorts, Policy last only where a trade-off
//  policy is stated or it is the saved sort, and "In a public list" only while it is saved. Neither
//  sheet keeps a table of its own. What stays in the shells is what the core does not hold: the
//  list's members (Assignee, Assigned by) and the other lists by name (List membership).

import AstridCore
import Foundation

enum ListSortFilterChoices {

    /// The list fields the sheet writes, as the core names them.
    enum Field: String, CaseIterable {
        case sortBy, filterCompletion, filterAssignee, filterDueDate, filterPriority
        case filterAssignedBy, filterRepeating, filterInLists
    }

    /// One choice: the value it writes and the key that says it.
    struct Choice: Identifiable, Equatable {
        let value: String
        let titleKey: String
        var id: String { value }
        var label: String { NSLocalizedString(titleKey, comment: "") }
    }

    /// Every group's choices for a list set to `settings`. A pick that names one of the person's
    /// lists ("Also in …") is left out: the sheet offers those itself, by name.
    static func choices(for settings: ListFilterSettings, policyStated: Bool = false) -> [Field: [Choice]] {
        let answer: ListFilterOptions
        do {
            answer = try CoreRules.listFilterOptions(settings, policyStated: policyStated)
        } catch {
            AppLog.debug("❌ [ListSortFilterChoices] listFilterOptions failed: \(error)")
            return [:]
        }
        var choices: [Field: [Choice]] = [:]
        for group in answer.groups {
            guard let field = Field(rawValue: group.field) else { continue }
            choices[field] = group.picks
                .filter { $0.title == nil && !$0.value.hasPrefix("list:") }
                .map { Choice(value: $0.value, titleKey: $0.titleKey) }
        }
        return choices
    }

    /// One group's choices.
    static func choices(_ field: Field, for settings: ListFilterSettings, policyStated: Bool = false) -> [Choice] {
        choices(for: settings, policyStated: policyStated)[field] ?? []
    }

    /// What the sheet reads off a list.
    static func settings(_ list: TaskList) -> ListFilterSettings {
        ListFilterSettings(
            id: list.id, name: list.name, sortBy: list.sortBy, filterCompletion: list.filterCompletion,
            filterPriority: list.filterPriority, filterDueDate: list.filterDueDate,
            filterAssignee: list.filterAssignee, filterAssignedBy: list.filterAssignedBy,
            filterRepeating: list.filterRepeating, filterInLists: list.filterInLists)
    }
}
