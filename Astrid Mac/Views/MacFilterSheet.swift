//  MacFilterSheet.swift
//  Astrid for Mac — native filter editor for a list (Task a2bf6ccb). Its own sheet went in
//  AITD-553; the editor is List Settings ▸ Filters, and these are its controls.
//
//  Previously Mac filters were READ-ONLY (the empty state told users to "adjust filters on iOS or
//  the web"). This writes the saved sort/filter fields through the canonical service
//  (ListService.updateListAdvanced → optimistic + offline + server), and the SHARED
//  astrid-core's rowsForList immediately reflects them in the task list — same result as iOS.
//
//  Those fields are the VIEWER's since AITD-394: the server keys them (userId, listId) and
//  overlays them onto the list payload on read. The wire contract is unchanged, so nothing here
//  had to move — but this sheet writes only view fields, and that is now load-bearing rather
//  than tidy. Adding a list-level field to its payload would make every filter change also
//  write that field for everybody.

#if os(macOS)
import SwiftUI

/// The sort and filter controls for one list.
///
/// Sort and the filters are the VIEWER's own (AITD-394); "saved filter" and "show subtasks"
/// are columns of the shared list row. An owner or admin can, on purpose, make their view the
/// list's default for everyone without one of their own, and Clear returns a person to that
/// default (ADEV-698, core ADEV-694, `ListDefaultView`).
struct MacListSortFiltersContent: View {
    let list: TaskList

    /// The sort and the filters while they are changed here, as iOS's tab keeps them (ADEV-1451).
    @StateObject private var editor = ListViewEditor()
    /// Whether this list decides membership by filter rather than by what is in it.
    @State private var isVirtual: Bool
    /// Per-list inline subtasks (ba1deb9d). HERE, not in the edit sheet: it decides what the
    /// list RENDERS, which is the question every other control on this sheet answers. Web says
    /// the same thing in list-sort-and-filters.tsx, and iOS keeps it in Sort & Filters.
    @State private var showSubtasks: Bool
    /// Whether a trade-off policy applies, which offers the Policy sort (ADEV-321).
    @ObservedObject private var tradeoffPolicy = ListTradeoffPolicyService.shared
    /// For `followsDefaultView`, which the sheet's controls depend on (ADEV-698).
    @ObservedObject private var listService = ListService.shared
    /// For the board state's columns (ADEV-969).
    @ObservedObject private var projectService = ProjectService.shared

    init(list: TaskList) {
        self.list = list
        _isVirtual = State(initialValue: list.isVirtual ?? false)
        _showSubtasks = State(initialValue: ListSubtaskVisibility.listShowsSubtasks(list.showSubtasks))
    }

    /// The core's `listFilterOptions` for the list as it is set now.
    private var rows: [ListSortFilterChoices.Row] {
        ListSortFilterChoices.listRows(
            view, lists: listService.lists, projects: projectService.projects,
            people: ListMemberService.people(on: [currentList]),
            policyStated: tradeoffPolicy.isStated(listId: list.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // A grid, not a scrolling Form (AITD-553: "make it so that the filter list doesn't
            // need to scroll"). It takes the height its rows need; the host decides what happens
            // on a screen too short for that.
            MacFilterGrid {
                // Sort lives WITH the filters and persists, exactly like iOS — the old Mac sort
                // was a window-local override that never persisted or synced (2b886104). It is
                // saved per-user against the list, not as a column of it (AITD-394).
                MacSortFilterRows(rows: rows) { field, value in
                    editor.write([field: value], listId: list.id)
                }
            }

            // Saved filter: converts THIS list, exactly as web's checkbox and iOS's toggle do.
            // It used to create a NEW list and copy the filters over, pre-filled with this list's
            // name — so you got two lists with the same name, one real, one virtual (0e09b224).
            Toggle(isOn: $isVirtual) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("lists.saved_filter", comment: ""))
                    Text(NSLocalizedString("list.smart_list_description", comment: ""))
                        .macFont(.caption).foregroundStyle(Theme.textMuted)
                }
            }
            .onChange(of: isVirtual) { _, on in setSavedFilter(on) }

            Toggle(isOn: $showSubtasks) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("lists.show_subtasks", comment: ""))
                    Text(NSLocalizedString("lists.show_subtasks_footer", comment: ""))
                        .macFont(.caption).foregroundStyle(Theme.textMuted)
                }
            }
            .onChange(of: showSubtasks) { _, on in saveShowSubtasks(on) }
            .task(id: list.id) { await tradeoffPolicy.load(listId: list.id) }

            HStack {
                Button(NSLocalizedString("mac.clear_filters", comment: "")) { clearFilters() }
                    .disabled(!canClear)
                // The one new control of the list's shared default view (ADEV-698): shown only
                // to whom core allows, and not while already looking at the default.
                if ListDefaultView.offersMakeDefault(currentList, userId: AuthManager.shared.userId) {
                    Button(NSLocalizedString("lists.make_default_for_everyone", comment: "")) {
                        AppActions.perform("Make default view") {
                            _ = try await ListService.shared.setListDefaultView(listId: list.id)
                        }
                    }
                }
                Spacer()
            }
        }
    }

    /// The list as the cache holds it now: `followsDefaultView` changes under this sheet as the
    /// person edits a filter or an admin's default arrives.
    private var currentList: TaskList {
        listService.lists.first { $0.id == list.id } ?? list
    }

    /// The list with the changes still being saved over it.
    private var view: TaskList { editor.view(of: currentList) }

    /// Clear is offered with something to clear — or, on a list with a default, while the person
    /// has a view of their own to leave.
    private var canClear: Bool {
        ListViewFilters.hidesTasksInList(view)
            || (ListDefaultView.clearAction(for: currentList) == .returnToDefault
                && currentList.followsDefaultView == false)
    }

    private func clearFilters() {
        switch ListDefaultView.clearAction(for: currentList) {
        case .returnToDefault:
            AppActions.perform("Return to list default view") {
                _ = try await ListService.shared.returnToListDefaultView(listId: list.id)
            }
        case .clearFilters:
            // Clears every row the sheet draws — leaving repeating and assigned-by behind made
            // "Clear filters" a half-truth (task 70d849f8). The sort hides nothing, so it stays.
            editor.write(ListSortFilterChoices.clearing(rows, keepingSort: true), listId: list.id)
        }
    }

    /// Only an actual change is sent — an unrelated edit must never carry a value that resets
    /// someone's toggle. Same guard iOS uses.
    private func saveShowSubtasks(_ on: Bool) {
        guard let value = ListSubtaskVisibility.payloadValue(original: list.showSubtasks,
                                                             edited: on) else { return }
        AppActions.perform("Update show subtasks") {
            _ = try await ListService.shared.updateListAdvanced(listId: list.id,
                                                                updates: ["showSubtasks": value])
        }
    }

    /// Convert this list to a saved filter, or back (task 0e09b224).
    ///
    /// Reversible on purpose: no task moves either way, because `isVirtual` changes how
    /// membership is DECIDED, not what belongs to the list. Reverting leaves the filters in
    /// place rather than wiping a setup the user might be about to switch straight back on.
    private func setSavedFilter(_ on: Bool) {
        let view = view
        func value(_ field: SortFilterField) -> String { view[field] ?? field.off ?? "" }
        let updates = on
            ? MacListFilter.smartListUpdates(
                completion: value(.filterCompletion), priority: value(.filterPriority),
                dueDate: value(.filterDueDate), assignee: value(.filterAssignee), sortBy: value(.sortBy),
                repeating: value(.filterRepeating), assignedBy: value(.filterAssignedBy))
            : MacListFilter.revertToNormalListUpdates()
        AppActions.perform(on ? "Save as Smart List" : "Convert to normal list") {
            _ = try await ListService.shared.updateListAdvanced(listId: list.id, updates: updates)
        }
    }
}

/// The filter rows as a two-column grid that sizes to its content — label, then a menu picker —
/// on a themed card. Shared by List Settings' Filters tab and My Tasks' filter popover, so the
/// two cannot drift (AITD-553). It replaced a `Form`, which is a scroll view with a fixed frame:
/// six filters in 300pt scrolled.
struct MacFilterGrid<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.bgSecondary))
    }
}

/// The sort and filter rows of a `MacFilterGrid` (ADEV-1440, ADEV-1451), in the core's order: List
/// Settings' Filters tab and a project's Sort & Filters (`MacProjectSortFilters`) both draw these;
/// what a change saves is theirs. iOS's are `SortFilterPickers`.
struct MacSortFilterRows: View {
    let rows: [ListSortFilterChoices.Row]
    var showsSort = true
    /// Saves one field; nil clears it.
    let write: (SortFilterField, String?) -> Void

    var body: some View {
        if showsSort {
            MacFilterRows.header(NSLocalizedString("actions.sort", comment: ""))
            ForEach(rows.filter { $0.field == .sortBy }) { row($0) }
        }
        MacFilterRows.header(NSLocalizedString("lists.filters", comment: ""))
        ForEach(rows.filter { $0.field != .sortBy }) { row($0) }
    }

    @ViewBuilder
    private func row(_ row: ListSortFilterChoices.Row) -> some View {
        switch row.control {
        case .single(let choices, let people, let selected):
            MacFilterRows.row(row.title, selection: Binding(get: { selected }, set: { write(row.field, $0) }),
                              options: (choices + people).map { .init($0.value, $0.label) })
        case .multi(let multi):
            multiSelect(row, multi)
        }
    }

    /// Board state (ADEV-969): the board's columns with checkmarks, every one ticked until you
    /// untick it, as iOS's menu.
    private func multiSelect(_ row: ListSortFilterChoices.Row, _ multi: ListSortFilterChoices.Multi) -> some View {
        GridRow {
            MacFilterRows.label(row.title)
            Menu(multi.summary) {
                ForEach(multi.toggles) { toggle in
                    Toggle(toggle.label, isOn: Binding(get: { toggle.isShown }, set: { _ in write(row.field, toggle.value) }))
                }
                if let showAll = multi.showAll {
                    Divider()
                    Button(showAll.label) { write(row.field, showAll.value) }
                }
            }
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier(row.accessibilityId)
        }
    }
}

/// The rows a `MacFilterGrid` holds.
enum MacFilterRows {
    /// A section label spanning both columns.
    static func header(_ title: String) -> some View {
        GridRow {
            Text(title).macFont(.caption).foregroundStyle(Theme.textMuted)
                .gridCellColumns(2)
        }
    }

    /// A row's label, in the first column.
    static func label(_ title: String) -> some View {
        Text(title).foregroundStyle(Theme.textPrimary)
            .gridColumnAlignment(.leading)
    }

    static func row(_ title: String, selection: Binding<String>,
                    options: [MacListFilter.Option]) -> some View {
        GridRow {
            label(title)
            Picker(title, selection: selection) {
                ForEach(options) { Text($0.label).tag($0.value) }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
#endif
