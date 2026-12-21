import AstridCore
import SwiftUI

/// Sort & Filters tab for list settings
struct ListSortFiltersTab: View {
    @ThemedPalette private var palette
    @StateObject private var listService = ListService.shared
    @ObservedObject private var memberService = ListMemberService.shared
    /// Whether a trade-off policy applies, which offers the Policy sort (ADEV-321).
    @ObservedObject private var tradeoffPolicy = ListTradeoffPolicyService.shared
    /// For the board-state picker's columns (ADEV-969).
    @ObservedObject private var projectService = ProjectService.shared

    let list: TaskList
    let onUpdate: (TaskList) -> Void

    @State private var sortBy: String
    @State private var filterPriority: String
    @State private var filterAssignee: String
    @State private var filterDueDate: String
    @State private var filterCompletion: String
    @State private var filterAssignedBy: String
    @State private var filterRepeating: String
    @State private var filterInLists: String
    @State private var isFavorite: Bool
    /// Per-list inline subtasks (ba1deb9d). Lives here rather than in Admin because it is a
    /// question about what this list RENDERS, same as every other control on this tab.
    @State private var showSubtasks: Bool
    @State private var isVirtual: Bool
    /// One filter save at a time; a change made during a save is saved after it (ADEV-1037).
    @State private var saveQueue = LatestSaveQueue()

    init(list: TaskList, onUpdate: @escaping (TaskList) -> Void) {
        self.list = list
        self.onUpdate = onUpdate
        _sortBy = State(initialValue: list.sortBy ?? "auto")
        _filterPriority = State(initialValue: list.filterPriority ?? "all")
        _filterAssignee = State(initialValue: list.filterAssignee ?? "all")
        _filterDueDate = State(initialValue: list.filterDueDate ?? "all")
        _filterCompletion = State(initialValue: list.filterCompletion ?? "default")
        _filterAssignedBy = State(initialValue: list.filterAssignedBy ?? "all")
        _filterRepeating = State(initialValue: list.filterRepeating ?? "all")
        _filterInLists = State(initialValue: list.filterInLists ?? "dont_filter")
        _isFavorite = State(initialValue: list.isFavorite ?? false)
        // Seeded through the shared rule, so "absent means SHOW" is stated in one place.
        _showSubtasks = State(initialValue: ListSubtaskVisibility.listShowsSubtasks(list.showSubtasks))
        _isVirtual = State(initialValue: list.isVirtual ?? false)
    }

    /// What each picker offers: astrid-core's `listFilterOptions` for the sheet as it is set now
    /// (ADEV-1048, core ADEV-1053). Policy comes last where a trade-off policy is stated or it is
    /// the saved sort; "In a public list" only while it is saved.
    private var choices: [ListSortFilterChoices.Field: [ListSortFilterChoices.Choice]] {
        ListSortFilterChoices.choices(
            for: ListFilterSettings(
                id: list.id, name: list.name, sortBy: sortBy, filterCompletion: filterCompletion,
                filterPriority: filterPriority, filterDueDate: filterDueDate, filterAssignee: filterAssignee,
                filterAssignedBy: filterAssignedBy, filterRepeating: filterRepeating, filterInLists: filterInLists),
            policyStated: tradeoffPolicy.isStated(listId: list.id))
    }

    private func options(_ field: ListSortFilterChoices.Field) -> some View {
        ForEach(choices[field] ?? []) { choice in
            Text(choice.label).tag(choice.value)
        }
    }

    var body: some View {
        Form {
            // Sort By
            Section(NSLocalizedString("lists.sort_by", comment: "")) {
                Picker(NSLocalizedString("lists.sort_order", comment: ""), selection: $sortBy) {
                    options(.sortBy)
                }
                .onChange(of: sortBy) { oldValue, newValue in
                    AppLog.debug("🔄 [ListSortFiltersTab] sortBy changed: \(oldValue) → \(newValue)")
                    saveSettings()
                }
            }

            // Filters (consolidated section)
            Section(NSLocalizedString("lists.filters", comment: "")) {
                // Task Completion
                Picker(NSLocalizedString("lists.task_completion", comment: ""), selection: $filterCompletion) {
                    options(.filterCompletion)
                }
                .onChange(of: filterCompletion) { oldValue, newValue in
                    AppLog.debug("🔄 [ListSortFiltersTab] filterCompletion changed: \(oldValue) → \(newValue)")
                    saveSettings()
                }

                // Assignee
                Picker(NSLocalizedString("tasks.assignee", comment: ""), selection: $filterAssignee) {
                    options(.filterAssignee)

                    if !memberService.members.isEmpty {
                        Divider()
                        ForEach(memberService.members) { member in
                            Text(member.displayName).tag(member.id)
                        }
                    }
                }
                .onChange(of: filterAssignee) { saveSettings() }

                // Due Date
                Picker(NSLocalizedString("tasks.due_date", comment: ""), selection: $filterDueDate) {
                    options(.filterDueDate)
                }
                .onChange(of: filterDueDate) { saveSettings() }

                // Priority
                Picker(NSLocalizedString("tasks.priority", comment: ""), selection: $filterPriority) {
                    options(.filterPriority)
                }
                .onChange(of: filterPriority) { saveSettings() }

                // Assigned By (Task Creator)
                Picker(NSLocalizedString("lists.assigned_by", comment: ""), selection: $filterAssignedBy) {
                    options(.filterAssignedBy)

                    if !memberService.members.isEmpty {
                        Divider()
                        ForEach(memberService.members) { member in
                            Text(member.displayName).tag(member.id)
                        }
                    }
                }
                .onChange(of: filterAssignedBy) { saveSettings() }

                // Repeating Status
                Picker(NSLocalizedString("lists.repeating", comment: ""), selection: $filterRepeating) {
                    options(.filterRepeating)
                }
                .onChange(of: filterRepeating) { saveSettings() }

                // List Membership
                Picker(NSLocalizedString("lists.list_membership", comment: ""), selection: $filterInLists) {
                    options(.filterInLists)
                    // Also in one named list or label (ADEV-702, core D76): filters the list, and
                    // the board, by another list. Names are the lists' own, not copy.
                    ForEach(ListViewFilters.inListChoices(listService.lists, for: list.id)) { choice in
                        Text(verbatim: choice.name).tag(choice.value)
                    }
                }
                .onChange(of: filterInLists) { saveSettings() }

                boardStatePicker
            }

            // Clear Filters — and, on a list whose server knows about a shared default view, the
            // way back to it (ADEV-698). The one new control, "make this the default for
            // everyone", sits beside it and is shown only to whom core allows.
            Section {
                Button(NSLocalizedString("lists.clear_all_filters", comment: "")) {
                    clearFilters()
                }
                .foregroundColor(Theme.accent)

                if ListDefaultView.offersMakeDefault(currentList, userId: AuthManager.shared.userId) {
                    Button(NSLocalizedString("lists.make_default_for_everyone", comment: "")) {
                        makeDefaultForEveryone()
                    }
                    .foregroundColor(Theme.accent)
                }
            }

            // Per-list inline subtasks (ba1deb9d). Separate from the account-wide Sub-tasks
            // display setting: that one decides whether subtasks appear inline ANYWHERE, this one
            // is for the case where one list is a deep project and another is a flat inbox.
            Section {
                Toggle(isOn: $showSubtasks) {
                    HStack(spacing: Theme.spacing8) {
                        Image(systemName: "list.bullet.indent")
                            .foregroundColor(palette.textMuted)
                        Text(NSLocalizedString("lists.show_subtasks", comment: ""))
                            .foregroundColor(palette.textPrimary)
                    }
                }
                .onChange(of: showSubtasks) { _, newValue in
                    saveShowSubtasks(newValue)
                }

                Text(NSLocalizedString("lists.show_subtasks_footer", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textMuted)
            }

            // Favorite Toggle
            Section {
                Toggle(isOn: $isFavorite) {
                    HStack(spacing: Theme.spacing8) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .foregroundColor(isFavorite ? .yellow : (palette.textMuted))
                        Text(NSLocalizedString("lists.favorite", comment: ""))
                            .foregroundColor(palette.textPrimary)
                    }
                }
                .onChange(of: isFavorite) { _, newValue in
                    // Save favorite status directly to backend
                    _Concurrency.Task {
                        do {
                            try await listService.toggleFavorite(listId: list.id, isFavorite: newValue)
                            AppLog.debug("✅ [ListSortFiltersTab] Toggled favorite for list: \(list.name) to \(newValue)")
                        } catch {
                            AppLog.debug("❌ [ListSortFiltersTab] Failed to toggle favorite: \(error)")
                            // Revert on error
                            isFavorite = !newValue
                        }
                    }
                }

                if isFavorite {
                    Text(NSLocalizedString("lists.favorite_description", comment: ""))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textMuted)
                }
            }

            // Saved Filter Toggle
            Section {
                Toggle(isOn: $isVirtual) {
                    HStack(spacing: Theme.spacing8) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .foregroundColor(palette.textPrimary)
                        Text(NSLocalizedString("lists.saved_filter", comment: ""))
                            .foregroundColor(palette.textPrimary)
                    }
                }
                .onChange(of: isVirtual) { _, newValue in
                    // Save virtual status directly to backend
                    _Concurrency.Task {
                        do {
                            _ = try await listService.updateListAdvanced(
                                listId: list.id,
                                updates: ["isVirtual": newValue]
                            )
                            AppLog.debug("✅ [ListSortFiltersTab] Toggled saved filter for list: \(list.name) to \(newValue)")
                        } catch {
                            AppLog.debug("❌ [ListSortFiltersTab] Failed to toggle saved filter: \(error)")
                            // Revert on error
                            isVirtual = !newValue
                        }
                    }
                }

                if isVirtual {
                    Text(NSLocalizedString("lists.saved_filter_description", comment: ""))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textMuted)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.bgPrimary)
        .task {
            await loadMembers()
        }
        .task(id: list.id) { await tradeoffPolicy.load(listId: list.id) }
    }

    /// Board state (ADEV-969): a multi-select over the board's columns, every one ticked until
    /// you untick it — "only Ideas", or "Waiting and Ideas". Unticking the last one shows all.
    /// The list's own `filterHiddenStatuses`, saved like the other filters (ADEV-993).
    private var boardStatePicker: some View {
        let columns = ListStatusFilter.columns(for: list, projects: projectService.projects)
        let hidden = ListStatusFilter.hidden(in: currentList)
        return Menu {
            ForEach(columns) { column in
                Toggle(column.name, isOn: Binding(
                    get: { !hidden.contains(column.id) },
                    set: { _ in
                        saveHiddenStatuses(ListStatusFilter.toggle(column.id, hidden: hidden, columns: columns))
                    }))
            }
            if !hidden.isEmpty {
                Divider()
                Button(NSLocalizedString("lists.board_state.show_all", comment: "")) {
                    saveHiddenStatuses([])
                }
            }
        } label: {
            HStack {
                Text(NSLocalizedString("lists.board_state", comment: ""))
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Text(ListStatusFilter.summary(hidden: hidden, columns: columns))
                    .foregroundColor(palette.textMuted)
            }
        }
        // Several taps to pick "Waiting and Ideas": the menu stays open between them.
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier("boardStateFilter")
    }

    private var hasActiveFilters: Bool {
        return sortBy != "auto"
            || filterCompletion != "default"
            || filterPriority != "all"
            || filterDueDate != "all"
            || filterAssignee != "all"
            || filterAssignedBy != "all"
            || filterRepeating != "all"
            || filterInLists != "dont_filter"
            || !ListStatusFilter.hidden(in: currentList).isEmpty
    }

    /// The list as the cache holds it now: `followsDefaultView` changes under this view as the
    /// person edits a filter or an admin's default arrives.
    private var currentList: TaskList {
        listService.lists.first { $0.id == list.id } ?? list
    }

    private func clearFilters() {
        switch ListDefaultView.clearAction(for: currentList) {
        case .returnToDefault:
            _Concurrency.Task {
                do {
                    let updated = try await listService.returnToListDefaultView(listId: list.id)
                    onUpdate(updated)
                } catch {
                    AppLog.debug("❌ [ListSortFiltersTab] Failed to return to the list default: \(error)")
                }
            }
        case .clearFilters:
            sortBy = "auto"
            filterPriority = "all"
            filterAssignee = "all"
            filterDueDate = "all"
            filterCompletion = "default"
            filterAssignedBy = "all"
            filterRepeating = "all"
            filterInLists = "dont_filter"
            // Keep favorite status (user intent to favorite should persist)
            saveSettings()
            // The board-state filter is the list's too (ADEV-993); returning to the default
            // drops it with the rest.
            saveHiddenStatuses([])
        }
    }

    private func makeDefaultForEveryone() {
        _Concurrency.Task {
            do {
                let updated = try await listService.setListDefaultView(listId: list.id)
                onUpdate(updated)
            } catch {
                AppLog.debug("❌ [ListSortFiltersTab] Failed to set the list default view: \(error)")
            }
        }
    }

    private func loadMembers() async {
        do {
            try await memberService.fetchMembers(listId: list.id)
        } catch {
            AppLog.debug("❌ Failed to load members: \(error)")
        }
    }

    /// Written on its own, NOT through saveSettings(): that builds a payload of every filter
    /// field each time, so folding this in would send showSubtasks on every unrelated change —
    /// exactly what ListSubtaskVisibility.payloadValue exists to prevent. Same shape as the
    /// Favorite toggle, which also writes directly.
    private func saveShowSubtasks(_ newValue: Bool) {
        guard let value = ListSubtaskVisibility.payloadValue(original: list.showSubtasks,
                                                             edited: newValue) else { return }
        _Concurrency.Task {
            do {
                let updated = try await listService.updateListAdvanced(listId: list.id,
                                                                       updates: ["showSubtasks": value])
                onUpdate(updated)
            } catch {
                AppLog.debug("❌ [ListSortFiltersTab] Failed to save showSubtasks: \(error)")
                showSubtasks = !newValue   // revert, as the favorite toggle does
            }
        }
    }

    /// The board-state filter, through the list service (ADEV-993).
    private func saveHiddenStatuses(_ hidden: [String]) {
        _Concurrency.Task {
            do {
                try await listService.setHiddenStatuses(hidden, listId: list.id)
            } catch {
                AppLog.debug("❌ [ListSortFiltersTab] Failed to save the board-state filter: \(error)")
            }
        }
    }

    private func saveSettings() {
        AppLog.debug("🔧🔧🔧 [ListSortFiltersTab] saveSettings() CALLED")
        AppLog.debug("  - list.id: \(list.id)")
        AppLog.debug("  - list.name: \(list.name)")
        AppLog.debug("  - filterCompletion: \(filterCompletion)")
        AppLog.debug("  - sortBy: \(sortBy)")
        AppLog.debug("  - isSaving: \(saveQueue.isSaving)")

        // Save filter settings directly to backend (like isFavorite and isVirtual do).
        // The state is captured now; a save already in flight runs first and this one after it
        // (ADEV-1037 — skipping it here used to drop the change).
        let updates: [String: Any] = [
            "sortBy": sortBy,
            "filterPriority": filterPriority,
            "filterAssignee": filterAssignee,
            "filterDueDate": filterDueDate,
            "filterCompletion": filterCompletion,
            "filterAssignedBy": filterAssignedBy,
            "filterRepeating": filterRepeating,
            "filterInLists": filterInLists
        ]

        // Notify parent of the update for UI refresh, with the state this save sends.
        var updated = list
        updated.sortBy = sortBy
        updated.filterPriority = filterPriority
        updated.filterAssignee = filterAssignee
        updated.filterDueDate = filterDueDate
        updated.filterCompletion = filterCompletion
        updated.filterAssignedBy = filterAssignedBy
        updated.filterRepeating = filterRepeating
        updated.filterInLists = filterInLists
        updated.isFavorite = isFavorite
        updated.isVirtual = isVirtual

        let listService = listService
        let listId = list.id
        let onUpdate = onUpdate

        saveQueue.submit {
            AppLog.debug("📤 [ListSortFiltersTab] Calling listService.updateListAdvanced...")
            do {
                let result = try await listService.updateListAdvanced(
                    listId: listId,
                    updates: updates
                )
                AppLog.debug("✅✅✅ [ListSortFiltersTab] API SAVE SUCCEEDED")
                AppLog.debug("  - Returned filterCompletion: \(result.filterCompletion ?? "nil")")
                AppLog.debug("  - Returned sortBy: \(result.sortBy ?? "nil")")

                // Also verify local listService state
                if let localList = listService.lists.first(where: { $0.id == listId }) {
                    AppLog.debug("  - Local list filterCompletion: \(localList.filterCompletion ?? "nil")")
                }

                onUpdate(updated)
            } catch {
                // Local 404 only — updateListAdvanced swallows a server refusal and returns
                // the optimistic list, so the sort and filters really can be lost with this
                // catch never running. That is AITD-410, not something to report here.
                AppLog.debug("❌ [ListSortFiltersTab] SAVE FAILED: \(type(of: error)) \(error)")
            }
        }
    }
}
