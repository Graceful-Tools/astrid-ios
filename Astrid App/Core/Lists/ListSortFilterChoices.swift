//  ListSortFilterChoices.swift
//  Astrid — the rows a Sort & Filters sheet draws, for a list and a project, on iOS and Mac alike
//  (ADEV-1048, ADEV-1440, ADEV-1451; CONTRACTS D81).
//
//  Which rows there are, in what order, and what each offers is astrid-core's answer:
//  `listFilterOptions` for a list, `projectViewFilterOptions` for a project. A filter the core adds
//  is a row here with nothing to change. What stays in the shells is what the core does not hold:
//  the people (Assignee, Assigned by) and a list's other lists by name (List membership).

import AstridCore
import Foundation

enum ListSortFilterChoices {

    /// One choice: the value it writes and the key that says it.
    struct Choice: Identifiable, Equatable {
        let value: String
        let titleKey: String
        /// A list's or a person's own name, for a choice that names one; it is not copy.
        var name: String?
        var id: String { value }
        var label: String { name ?? NSLocalizedString(titleKey, comment: "") }
    }

    /// One switch of a multi-select.
    struct Toggle: Identifiable, Equatable {
        let id: String
        let label: String
        let isShown: Bool
        /// What a tap writes: the whole new value, nil to show everything.
        let value: String?
    }

    /// A multi-select: its switches, what its closed control says, and the row that shows
    /// everything again, offered only while something is hidden.
    struct Multi: Equatable {
        struct ShowAll: Equatable {
            let label: String
            let value: String?
        }

        let toggles: [Toggle]
        let summary: String
        let showAll: ShowAll?
    }

    struct Row: Identifiable, Equatable {
        enum Control: Equatable {
            /// One of `choices`, or one of `people`, which come after them.
            case single(choices: [Choice], people: [Choice], selected: String)
            case multi(Multi)
        }

        let field: SortFilterField
        let titleKey: String
        let control: Control

        var id: String { field.rawValue }
        var title: String { NSLocalizedString(titleKey, comment: "") }
        /// What clearing the row writes.
        var cleared: String? {
            if case .multi = control { return nil }
            return field.off
        }
        var accessibilityId: String {
            field == .filterHiddenStatuses ? "boardStateFilter" : "sortFilter.\(field.rawValue)"
        }
    }

    // MARK: - The rows

    /// A list's rows. `lists` are the ones "in lists" can name, `projects` say the board's columns.
    static func listRows(_ list: TaskList, lists: [TaskList], projects: [Project], people: [User],
                         policyStated: Bool) -> [Row] {
        let states = list.projectId.flatMap { BoardColumnStates.of(projectId: $0, projects: projects, lists: [list]) }
        guard let answer = options(for: list, customStates: states, policyStated: policyStated) else { return [] }
        return rows(answer, view: list, customStates: states, people: people,
                    namedLists: ListViewFilters.inListChoices(lists, for: list.id)
                        .map { Choice(value: $0.value, titleKey: "", name: $0.name) })
    }

    /// A project's rows: a list's, with List among the sorts and "in lists" naming only the
    /// project's lists. `view` is the person's saved view (`ProjectViewRule.savedView`).
    static func projectRows(projectId: String, savedListIds: [String]?, view: TaskList, lists: [TaskList],
                            projects: [Project], people: [User], wide: Bool) -> [Row] {
        let states = BoardColumnStates.of(projectId: projectId, projects: projects, lists: lists)
        let saved = Set(savedListIds ?? [])
        let request = ProjectRequest(
            projectId: projectId, savedListIds: savedListIds,
            lists: lists.filter { $0.projectId == projectId || saved.contains($0.id) },
            view: view.sortAndFilters, customStates: states, wide: wide)
        guard let answer = ask(request) else { return [] }
        return rows(answer, view: view, customStates: states, people: people)
    }

    /// The core's answer as rows. A group whose kind this build does not know is left out.
    static func rows(_ answer: ListFilterOptions, view: TaskList, customStates: [ProjectCustomState]? = nil,
                     people: [User] = [], namedLists: [Choice] = []) -> [Row] {
        answer.groups.compactMap { group in
            let field = SortFilterField(rawValue: group.field)
            let control: Row.Control
            switch group.kind {
            case .single:
                // A saved list the answer has no name for is gone; the picker is then blank.
                let picks = group.picks.filter { $0.title != nil || !$0.value.hasPrefix("list:") }
                let saved = view[field].flatMap { $0.isEmpty ? nil : $0 }
                control = .single(
                    choices: picks.map { Choice(value: $0.value, titleKey: key($0.titleKey), name: $0.title) }
                        + (field == .filterInLists ? namedLists : []),
                    people: field == .filterAssignee || field == .filterAssignedBy
                        ? people.map { Choice(value: $0.id, titleKey: "", name: $0.displayName) } : [],
                    selected: saved ?? group.picks.first(where: \.isSelected)?.value ?? field.off ?? "")
            case .multi:
                guard let multi = group.multi else { return nil }
                control = .multi(self.multi(multi, isBoardState: field == .filterHiddenStatuses, customStates: customStates))
            case .unknown:
                return nil
            }
            return Row(field: field, titleKey: key(group.titleKey), control: control)
        }
    }

    /// What clearing every filter writes, and the sort unless `keepingSort`.
    static func clearing(_ rows: [Row], keepingSort: Bool) -> SortFilterPatch {
        var patch: SortFilterPatch = [:]
        for row in rows where !(keepingSort && row.field == .sortBy) {
            patch.updateValue(row.cleared, forKey: row.field)
        }
        return patch
    }

    // MARK: - One field's choices

    /// What `rows` offer for one field, people left out.
    static func choices(_ field: SortFilterField, in rows: [Row]) -> [Choice] {
        guard case .single(let choices, _, _)? = rows.first(where: { $0.field == field })?.control else { return [] }
        return choices
    }

    /// One field's choices on a list set to `list`'s sort and filters.
    static func choices(_ field: SortFilterField, for list: TaskList, policyStated: Bool = false) -> [Choice] {
        choices(field, in: listRows(list, lists: [], projects: [], people: [], policyStated: policyStated))
    }

    /// Whether any filter narrows `view`: the core's own answer, the board's states included.
    static func isFiltered(_ view: TaskList) -> Bool { options(for: view)?.isFiltered ?? false }

    // MARK: - Words

    /// The core's keys the app says under a key of its own. The sort's section is already headed
    /// "Sort By", so its row says "Sort Order".
    private static let appKeys = [
        "lists.sort_by": "lists.sort_order",
        "sort.list": "projects.sort_list",
        "filter.states.title": "lists.board_state",
        "filter.states.all": "lists.board_state.all",
        "filter.states.shown": "lists.board_state.shown",
        "filter.states.show_all": "lists.board_state.show_all",
    ]

    private static func key(_ coreKey: String) -> String { appKeys[coreKey] ?? coreKey }

    /// The built-in columns' words. The core names them in English; a board's own name for one wins.
    private static let builtInStates = [
        "__inbox__": "board.status.inbox", "ready": "board.status.ready", "doing": "board.status.doing",
        "waiting": "board.status.waiting", "__done__": "board.status.done",
    ]

    private static func multi(_ multi: FilterToggles, isBoardState: Bool, customStates: [ProjectCustomState]?) -> Multi {
        let renamed = Set((customStates ?? []).filter { !$0.name.isEmpty }
            .map { $0.role.trimmingCharacters(in: .whitespaces) })
        let toggles = multi.toggles.map { toggle in
            let builtIn = isBoardState && !renamed.contains(toggle.id) ? builtInStates[toggle.id] : nil
            return Toggle(id: toggle.id, label: builtIn.map { NSLocalizedString($0, comment: "") } ?? toggle.title,
                          isShown: toggle.isShown, value: toggle.value)
        }
        let summary = multi.summary.titleKey.map {
            String(format: NSLocalizedString(key($0), comment: ""), multi.summary.shown, multi.summary.total)
        } ?? toggles.first(where: \.isShown)?.label ?? multi.summary.title ?? ""
        return Multi(toggles: toggles, summary: summary, showAll: multi.showAll.map {
            .init(label: NSLocalizedString(key($0.titleKey), comment: ""), value: $0.value)
        })
    }

    // MARK: - Asking the core

    private struct ListRequest: Encodable {
        let kind = "listFilterOptions"
        let list: TaskList
        let customStates: [ProjectCustomState]?
        let policyStated: Bool
    }

    private struct ProjectRequest: Encodable {
        let kind = "projectViewFilterOptions"
        let projectId: String
        let savedListIds: [String]?
        let lists: [TaskList]
        let view: TaskList
        let customStates: [ProjectCustomState]?
        let wide: Bool
    }

    private static func options(for list: TaskList, customStates: [ProjectCustomState]? = nil,
                                policyStated: Bool = false) -> ListFilterOptions? {
        ask(ListRequest(list: list.sortAndFilters, customStates: customStates, policyStated: policyStated))
    }

    private static func ask(_ request: some Encodable) -> ListFilterOptions? {
        do {
            return try CoreRules.ask(request, as: ListFilterOptions.self)
        } catch {
            AppLog.debug("❌ [ListSortFilterChoices] filter options failed: \(error)")
            return nil
        }
    }
}
