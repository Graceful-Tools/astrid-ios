//  ProjectSortFiltersSheet.swift
//  iPhone/iPad: a project's Sort & Filters (ADEV-1440), opened from the sort button in the project
//  view's header. The same rows as a list's (`SortFilterPickers`), Board State included
//  (ADEV-1451); what they offer is the core's `projectViewFilterOptions`, and each change is saved
//  on the person's project view through `ProjectBoardRowsService`.

#if os(iOS)
import SwiftUI

struct ProjectSortFiltersSheet: View {
    let projectId: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var boardRows = ProjectBoardRowsService.shared
    // What the rows name: the project's lists and people, and its board's columns.
    @StateObject private var listService = ListService.shared
    @StateObject private var projectService = ProjectService.shared
    @ThemedPalette private var palette

    var body: some View {
        NavigationStack {
            Form {
                SortFilterPickers(rows: boardRows.sortFilterRows(
                    projectId: projectId, lists: listService.lists, projects: projectService.projects, wide: false)) { field, value in
                    _Concurrency.Task { await boardRows.save(field, value, projectId: projectId) }
                }

                Section {
                    // The "Filtered" line's Clear (ADEV-1708): the filters, not the sort.
                    Button(NSLocalizedString("lists.clear_all_filters", comment: "")) {
                        _Concurrency.Task { await boardRows.clearFilters(projectId: projectId) }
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
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
