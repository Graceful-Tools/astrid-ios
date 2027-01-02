//  FilteredLineRule.swift
//  The "Filtered" line over a list, a project and My Tasks, on iOS and Mac alike (ADEV-1708, core
//  ADEV-1706). What it says and what its Clear does is astrid-core's `filteredLine`; this hands over
//  the view each surface holds and puts the answer in words. `FilteredLineBar` draws it.

import AstridCore
import Foundation

@MainActor
enum FilteredLineRule {

    /// The line over a list, or nil when no filter is on. `live` is the list as a form still saving
    /// shows it.
    static func list(_ list: TaskList, live: TaskList? = nil, onBoard: Bool,
                     lists: [TaskList], projects: [Project]) -> FilteredLine? {
        guard mayBeFiltered(live ?? list) else { return nil }
        let states = list.projectId.flatMap { BoardColumnStates.of(projectId: $0, projects: projects, lists: [list]) }
        return ask(list, live: live, onBoard: onBoard, named: [list] + lists, customStates: states)
    }

    /// The line over a project, whose saved view is `view` (`ProjectViewRule.savedView`).
    static func project(_ projectId: String, view: TaskList, onBoard: Bool,
                        lists: [TaskList], projects: [Project]) -> FilteredLine? {
        guard mayBeFiltered(view) else { return nil }
        return ask(view, live: nil, onBoard: onBoard, named: lists,
                   customStates: BoardColumnStates.of(projectId: projectId, projects: projects, lists: lists))
    }

    /// The line over My Tasks, which has no board.
    static func myTasks(_ preferences: MyTasksPreferences, lists: [TaskList]) -> FilteredLine? {
        let view = view(of: preferences)
        guard mayBeFiltered(view) else { return nil }
        return ask(view, live: nil, onBoard: false, named: lists, customStates: nil)
    }

    /// My Tasks as the rule reads it: every saved priority, where its form shows the first.
    static func view(of preferences: MyTasksPreferences) -> TaskList {
        var view = preferences.asList
        if let priorities = preferences.filterPriority, view.filterPriority != "all" {
            view.filterPriority = priorities.map(String.init).joined(separator: ",")
        }
        return view
    }

    /// Whether the line over `list` stays hidden, given what was `remembered`, and what to remember
    /// now (ADEV-1754). Nil when the core could not answer.
    static func hidden(_ list: TaskList, remembered: [String]) -> HiddenLine? {
        do {
            return try CoreRules.ask(HiddenRequest(list: view(of: list), hidden: remembered), as: HiddenLine.self)
        } catch {
            AppLog.debug("❌ [FilteredLineRule] filteredLineHidden failed: \(error)")
            return nil
        }
    }

    // MARK: - Asking the core

    private struct HiddenRequest: Encodable {
        let kind = "filteredLineHidden"
        let list: TaskList
        let hidden: [String]
    }

    private struct Request: Encodable {
        let kind = "filteredLine"
        let list: TaskList
        let live: TaskList?
        let view: String
        let lists: [TaskList]
        let customStates: [ProjectCustomState]?
    }

    /// Whether any filter holds a value. The views ask as they draw, and mostly nothing is on.
    private static func mayBeFiltered(_ list: TaskList) -> Bool {
        !list.otherFilters.isEmpty || SortFilterField.onAList.contains { field in
            guard field != .sortBy, let value = list[field] else { return false }
            return !value.isEmpty && value != field.off
        }
    }

    private static func ask(_ list: TaskList, live: TaskList?, onBoard: Bool, named: [TaskList],
                            customStates: [ProjectCustomState]?) -> FilteredLine? {
        let request = Request(list: view(of: list), live: live.map(view(of:)), view: onBoard ? "board" : "list",
                              lists: namedBy(live ?? list, in: named), customStates: customStates)
        do {
            return try CoreRules.ask(request, as: FilteredLine?.self)
        } catch {
            AppLog.debug("❌ [FilteredLineRule] filteredLine failed: \(error)")
            return nil
        }
    }

    /// What the rule reads of a list: its sort and filters, and what they start from.
    private static func view(of list: TaskList) -> TaskList {
        var view = list.sortAndFilters
        view.followsDefaultView = list.followsDefaultView
        view.isVirtual = list.isVirtual
        view.virtualListType = list.virtualListType
        return view
    }

    /// Only the list and the people `view`'s filters name, so little is sent as a view draws.
    private static func namedBy(_ view: TaskList, in lists: [TaskList]) -> [TaskList] {
        let chosen = view.filterInLists.flatMap { value in lists.first { "list:\($0.id)" == value } }
        var named = chosen.map { [TaskList(id: $0.id, name: $0.name)] } ?? []
        let ids = [view.filterAssignee, view.filterAssignedBy].compactMap { $0 }.filter { $0 != "all" }
        guard !ids.isEmpty else { return named }
        // Under the name the sheet shows them by.
        let people = ListMemberService.people(on: lists).filter { ids.contains($0.id) }.map { person in
            var person = person
            person.name = person.displayName
            return person
        }
        if !people.isEmpty {
            var holder = TaskList(id: "people", name: "")
            holder.members = people
            named.append(holder)
        }
        return named
    }
}

// MARK: - Words

extension FilteredLine {
    var label: String { NSLocalizedString(labelKey, comment: "") }
    /// The filters, as the line says them: one, two, or the first and how many more.
    var words: String { textKey.map(said) ?? names.first ?? "" }
    /// The whole line for VoiceOver.
    var sentence: String { said(sentenceKey) }

    private func said(_ key: String) -> String {
        var names = names
        if let moreCount { names = [names.first ?? "", moreCount.formatted()] }
        return String(format: NSLocalizedString(key, comment: ""), arguments: names.map { $0 as CVarArg })
    }

    private var names: [String] { filters.map(\.words) }
}

extension FilteredLine.FilterName {
    var words: String {
        guard let titleKey else { return title.map(ListSortFilterChoices.columnName) ?? "" }
        let format = NSLocalizedString(ListSortFilterChoices.key(titleKey), comment: "")
        if let shown, let total { return String(format: format, shown, total) }
        return title.map { String(format: format, $0) } ?? format
    }
}

extension FilteredLine.HideLine {
    var title: String { NSLocalizedString(titleKey, comment: "") }
    var sentence: String { NSLocalizedString(sentenceKey, comment: "") }
}

extension FilteredLine.ClearFilters {
    var title: String { NSLocalizedString(titleKey, comment: "") }
    var sentence: String { NSLocalizedString(sentenceKey, comment: "") }
}

// MARK: - Clear

extension FilteredLine.ClearAction {
    /// The fields a Clear writes, for the surfaces with no default view to return to.
    var patch: SortFilterPatch {
        guard case .changes(let changes) = self else { return [:] }
        return Dictionary(uniqueKeysWithValues: changes.map { (SortFilterField(rawValue: $0.key), $0.value) })
    }
}

extension MyTasksPreferencesService {
    /// My Tasks' Clear, for the line and the form.
    func clearFilters() {
        guard let clear = FilteredLineRule.myTasks(preferences, lists: [])?.clear else { return }
        save(clear.action.patch)
    }
}
