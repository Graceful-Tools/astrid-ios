#if os(iOS)
import SwiftUI

/// iPhone/iPad: My Tasks' Sort & Filters. The same rows as a list's and a project's
/// (`SortFilterPickers`, ADEV-1556); what they offer is the core's answer for My Tasks, and each
/// change is saved on the account through `MyTasksPreferencesService`. The Mac's is
/// `MacMyTasksFilterSheet`.
struct MyTasksFilterSheet: View {
    @ThemedPalette private var palette
    @Environment(\.dismiss) var dismiss

    @StateObject private var preferencesService = MyTasksPreferencesService.shared
    // What the rows name: the lists, and the people on them.
    @StateObject private var listService = ListService.shared

    private var rows: [ListSortFilterChoices.Row] {
        preferencesService.preferences.sortFilterRows(
            lists: listService.lists, people: ListMemberService.people(on: listService.lists))
    }

    var body: some View {
        NavigationStack {
            Form {
                SortFilterPickers(rows: rows) { field, value in preferencesService.save([field: value]) }

                Section {
                    // The "Filtered" line's Clear (ADEV-1708): the filters, not the sort.
                    Button(NSLocalizedString("lists.clear_all_filters", comment: "")) {
                        preferencesService.clearFilters()
                    }
                    .foregroundColor(palette.accent)
                    .accessibilityIdentifier("myTasks.clearFilters")
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.bgPrimary)
            .navigationTitle(NSLocalizedString("lists.sort_and_filters", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                }
            }
        }
    }
}

#Preview {
    MyTasksFilterSheet()
}
#endif
