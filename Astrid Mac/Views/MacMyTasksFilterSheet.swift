//  MacMyTasksFilterSheet.swift
//  Astrid for Mac — My Tasks' filters (task ebdf94a1), a popover on its title bar button.
//
//  The rows are List Settings' own (`MacSortFilterRows`, ADEV-1556): every filter a list has but
//  Who, which is what My Tasks is. What they offer is the core's answer, and each change is saved on
//  the account through `MyTasksPreferencesService`, as iPhone and iPad's `MyTasksFilterSheet` saves
//  it. My Tasks has no list record, so a list's other settings are not here.
//
//  The sort is the header's menu (AITD-522), `MacSortMenu`, writing the same preferences (AITD-467).

#if os(macOS)
import SwiftUI
import AppKit

struct MacMyTasksFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preferences = MyTasksPreferencesService.shared
    // What the rows name: the lists, and the people on them.
    @StateObject private var listService = ListService.shared

    private var rows: [ListSortFilterChoices.Row] {
        preferences.preferences.sortFilterRows(
            lists: listService.lists, people: ListMemberService.people(on: listService.lists))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(NSLocalizedString("navigation.my_tasks", comment: ""))
                .macFont(.headline).foregroundStyle(Theme.textPrimary)

            // The same non-scrolling grid as List Settings' Filters tab (AITD-553).
            MacFilterGrid {
                MacSortFilterRows(rows: rows, showsSort: MacListChrome.myTasksSheetOffersSort) { field, value in
                    preferences.save([field: value])
                }
            }

            HStack {
                // Clears the filters, not the sort — as the list sheet's Clear does.
                Button(NSLocalizedString("mac.clear_filters", comment: "")) {
                    preferences.save(ListSortFilterChoices.clearing(rows, keepingSort: true))
                }
                .disabled(!ListViewFilters.hidesTasks(preferences.preferences))
                Spacer()
                Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return)
            }
        }
        .padding(20)
        // Wider when the screen has room (AITD-553); shown as a popover, so a click outside
        // closes it as well as Done.
        .frame(width: MacListChrome.filterPopoverWidth(
            screenWidth: NSScreen.main?.visibleFrame.width ?? 1440))
        .background(Theme.bgPrimary)
        .accessibilityIdentifier("myTasks.filterSheet")
    }
}
#endif
