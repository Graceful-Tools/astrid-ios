//  ProjectSortFiltersSheet.swift
//  iPhone/iPad: a project's Sort & Filters (ADEV-1440), opened from the sort button in the project
//  view's header. The same pickers as a list's (`SortFilterPickers`); what they offer is the core's
//  `projectViewFilterOptions`, and each change is saved on the person's project view through
//  `ProjectBoardRowsService`. Board State is a list's own field and a project's view has none.

#if os(iOS)
import SwiftUI

struct ProjectSortFiltersSheet: View {
    let projectId: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var boardRows = ProjectBoardRowsService.shared
    @StateObject private var listService = ListService.shared
    @ThemedPalette private var palette

    private var values: SortFilterValues {
        SortFilterValues(boardRows.savedView(projectId: projectId, sortBy: boardRows.sortBy(projectId: projectId)))
    }

    private var people: [User] {
        let rowIds = Set(boardRows.rowIds(projectId: projectId))
        return ListMemberService.people(on: listService.lists.filter { rowIds.contains($0.id) })
    }

    var body: some View {
        NavigationStack {
            Form {
                SortFilterPickers(
                    values: Binding(get: { values }, set: { save($0) }),
                    choices: boardRows.filterChoices[projectId] ?? [:], members: people) { EmptyView() }

                Section {
                    Button(NSLocalizedString("lists.clear_all_filters", comment: "")) {
                        _Concurrency.Task { await boardRows.clearFilters(projectId: projectId, keepingSort: false) }
                    }
                    .foregroundColor(palette.accent)
                    .accessibilityIdentifier("projectSortFilters.clear")
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.bgPrimary)
            .navigationTitle(NSLocalizedString("lists.sort_and_filters", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                        .accessibilityIdentifier("projectSortFilters.done")
                }
            }
            // The lists "in lists" names are the project's, so they are asked again when those change.
            .task(id: boardRows.rowIds(projectId: projectId)) {
                await boardRows.loadFilterChoices(projectId: projectId, wide: false)
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Each field that changed, as its own write.
    private func save(_ next: SortFilterValues) {
        for field in next.changes(from: values) {
            _Concurrency.Task { await boardRows.save(field, next[field], projectId: projectId) }
        }
    }
}
#endif
