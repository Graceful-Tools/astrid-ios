//  MacProjectSortFilters.swift
//  Astrid for Mac — a project's filters (ADEV-1440), beside its sort menu in the title bar where My
//  Tasks has its filter button. The rows are List Settings' own (`MacSortFilterRows`); what they
//  offer is the core's `projectViewFilterOptions`, and each change is saved on the person's project
//  view through `ProjectBoardRowsService`, as iPhone and iPad's sheet saves it. Board State is a
//  list's own field and a project's view has none.

#if os(macOS)
import SwiftUI

/// The title bar's filter button: the glyph fills while filters hide tasks, as My Tasks' does.
struct MacProjectFilterButton: View {
    let projectId: String
    /// Whether the board is drawn, where completion does not count.
    let onBoard: Bool

    @StateObject private var rows = ProjectBoardRowsService.shared
    @State private var showing = false

    var body: some View {
        let filtered = ListViewFilters.hidesTasks(
            rows.savedView(projectId: projectId, sortBy: rows.sortBy(projectId: projectId)), onBoard: onBoard)
        Button { showing = true } label: {
            Label(NSLocalizedString("actions.filter", comment: ""),
                  systemImage: filtered ? "line.3.horizontal.decrease.circle.fill"
                                        : "line.3.horizontal.decrease.circle")
        }
        .help(NSLocalizedString("mac.filter_tasks", comment: ""))
        .accessibilityValue(ListViewFilters.accessibilityValue(filtered: filtered))
        .accessibilityIdentifier("projectView.filter")
        .popover(isPresented: $showing, arrowEdge: .bottom) { MacProjectSortFilters(projectId: projectId) }
    }
}

/// The popover: every filter a list has, "in lists" naming the project's lists. The sort is the
/// menu beside the button.
struct MacProjectSortFilters: View {
    let projectId: String

    @Environment(\.dismiss) private var dismiss; @ThemedPalette private var palette
    @StateObject private var rows = ProjectBoardRowsService.shared
    @StateObject private var listService = ListService.shared

    private var values: SortFilterValues {
        SortFilterValues(rows.savedView(projectId: projectId, sortBy: rows.sortBy(projectId: projectId)))
    }

    private var people: [User] {
        let rowIds = Set(rows.rowIds(projectId: projectId))
        return ListMemberService.people(on: listService.lists.filter { rowIds.contains($0.id) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AstridTokens.Space.s16) {
            Text(verbatim: ProjectService.shared.project(id: projectId)?.name ?? "")
                .macFont(.headline).foregroundStyle(palette.textPrimary)

            MacFilterGrid {
                MacSortFilterRows(values: Binding(get: { values }, set: { save($0) }),
                                  choices: rows.filterChoices[projectId] ?? [:],
                                  showsSort: false, showsInLists: true, members: people)
            }

            HStack {
                // Clears the filters, not the sort, as a list's Clear does here.
                Button(NSLocalizedString("mac.clear_filters", comment: "")) {
                    _Concurrency.Task { await rows.clearFilters(projectId: projectId, keepingSort: true) }
                }
                .disabled(!values.isFiltering)
                .accessibilityIdentifier("projectSortFilters.clear")
                Spacer()
                Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return)
            }
        }
        .padding(Theme.spacing20)
        .frame(width: MacListChrome.filterPopoverWidth(
            screenWidth: NSScreen.main?.visibleFrame.width ?? 1440))
        .background(palette.bgPrimary)
        .accessibilityIdentifier("projectSortFilters")
    }

    /// Each field that changed, as its own write.
    private func save(_ next: SortFilterValues) {
        for field in next.changes(from: values) {
            _Concurrency.Task { await rows.save(field, next[field], projectId: projectId) }
        }
    }
}
#endif
