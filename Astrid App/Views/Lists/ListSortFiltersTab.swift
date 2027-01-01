import AstridCore
import SwiftUI

/// Sort & Filters tab for list settings
struct ListSortFiltersTab: View {
    @ThemedPalette private var palette
    @StateObject private var listService = ListService.shared
    @ObservedObject private var memberService = ListMemberService.shared
    /// Whether a trade-off policy applies, which offers the Policy sort (ADEV-321).
    @ObservedObject private var tradeoffPolicy = ListTradeoffPolicyService.shared
    /// For the board-state row's columns (ADEV-969).
    @ObservedObject private var projectService = ProjectService.shared
    /// The sort and the filters: shows a change at once and saves one at a time (ADEV-1451).
    @StateObject private var editor = ListViewEditor()

    let list: TaskList
    let onUpdate: (TaskList) -> Void

    @State private var isFavorite: Bool
    /// Per-list inline subtasks (ba1deb9d). Lives here rather than in Admin because it is a
    /// question about what this list RENDERS, same as every other control on this tab.
    @State private var showSubtasks: Bool
    @State private var isVirtual: Bool

    init(list: TaskList, onUpdate: @escaping (TaskList) -> Void) {
        self.list = list
        self.onUpdate = onUpdate
        _isFavorite = State(initialValue: list.isFavorite ?? false)
        // Seeded through the shared rule, so "absent means SHOW" is stated in one place.
        _showSubtasks = State(initialValue: ListSubtaskVisibility.listShowsSubtasks(list.showSubtasks))
        _isVirtual = State(initialValue: list.isVirtual ?? false)
    }

    /// The rows as the list is set now: astrid-core's `listFilterOptions` (ADEV-1048, ADEV-1451).
    /// Policy comes last among the sorts where a trade-off policy is stated or it is the saved sort.
    private var rows: [ListSortFilterChoices.Row] {
        ListSortFilterChoices.listRows(
            editor.view(of: currentList), lists: listService.lists, projects: projectService.projects,
            people: memberService.members, policyStated: tradeoffPolicy.isStated(listId: list.id))
    }

    var body: some View {
        Form {
            // The rows a project's sheet draws too (ADEV-1440), Board State included (ADEV-1451).
            SortFilterPickers(rows: rows) { field, value in
                editor.write([field: value], listId: list.id, saved: onUpdate)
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

    /// The list as the cache holds it now: `followsDefaultView` changes under this view as the
    /// person edits a filter or an admin's default arrives.
    private var currentList: TaskList {
        listService.lists.first { $0.id == list.id } ?? list
    }

    private func clearFilters() {
        let line = FilteredLineRule.list(currentList, live: editor.view(of: currentList), onBoard: false,
                                         lists: [], projects: [])
        switch ListDefaultView.clearAction(for: currentList, line: line) {
        case nil:
            break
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
            // As the "Filtered" line's Clear (ADEV-1708): every filter, not the sort.
            editor.clearFilters(listId: list.id, saved: onUpdate)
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

    /// Written on its own, NOT through `editor`, whose fields are the core's sort and filters:
    /// showSubtasks is sent only when it changes, which is what ListSubtaskVisibility.payloadValue
    /// is for. Same shape as the Favorite toggle, which also writes directly.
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
}
