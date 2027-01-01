//  MacFilteredLine.swift
//  Astrid for Mac — where the "Filtered" line (`FilteredLineBar`, ADEV-1708) sits over a list, My
//  Tasks and a project, and what its words open: the same popovers as the title bar's buttons.

#if os(macOS)
import AstridCore
import SwiftUI

/// Over a list's rows or board, or My Tasks.
struct MacFilteredLine: View {
    /// The open list; nil for My Tasks and for anything with no filters of its own.
    let list: TaskList?
    let isMyTasks: Bool
    let onBoard: Bool
    let openListSettings: () -> Void
    let openMyTasksFilters: () -> Void

    @ObservedObject private var preferences = MyTasksPreferencesService.shared
    @ObservedObject private var listService = ListService.shared
    @ObservedObject private var projectService = ProjectService.shared
    @ObservedObject private var auth = AuthManager.shared

    var body: some View {
        if isMyTasks {
            if let line = FilteredLineRule.myTasks(preferences.preferences, lists: listService.lists) {
                FilteredLineBar(line: line, onOpen: openMyTasksFilters) { preferences.clearFilters() }
                    .macFilteredLineMargins()
            }
        } else if let list, MacListMenu.offersListSettings(for: list, userId: auth.userId),
                  let line = FilteredLineRule.list(list, onBoard: onBoard, lists: listService.lists,
                                                   projects: projectService.projects) {
            FilteredLineBar(line: line, onOpen: openListSettings) {
                AppActions.perform("Clear filters") {
                    _ = try await listService.clearFilters(listId: list.id, onBoard: onBoard)
                }
            }
            .macFilteredLineMargins()
        }
    }
}

/// Over a project's list or board.
struct MacProjectFilteredLine: View {
    let projectId: String
    let onBoard: Bool

    @ObservedObject private var rows = ProjectBoardRowsService.shared
    @ObservedObject private var listService = ListService.shared
    @ObservedObject private var projectService = ProjectService.shared
    @State private var showing = false

    var body: some View {
        // A container that stays when the line goes, so clearing in the popover does not close it.
        VStack(spacing: .zero) {
            if let line = FilteredLineRule.project(
                projectId, view: rows.savedView(projectId: projectId, sortBy: rows.sortBy(projectId: projectId)),
                onBoard: onBoard, lists: listService.lists, projects: projectService.projects) {
                FilteredLineBar(line: line, onOpen: { showing = true }) {
                    _Concurrency.Task { await rows.clearFilters(projectId: projectId, onBoard: onBoard) }
                }
                .macFilteredLineMargins()
            }
        }
        .popover(isPresented: $showing, arrowEdge: .bottom) { MacProjectSortFilters(projectId: projectId) }
    }
}

extension View {
    /// This, with the line over it.
    func under(_ line: MacFilteredLine) -> some View {
        VStack(spacing: .zero) {
            line
            self
        }
    }
}

private extension View {
    func macFilteredLineMargins() -> some View { modifier(MacFilteredLineMargins()) }
}

/// The add bar's side margins, which are the rows', on the page's colour.
private struct MacFilteredLineMargins: ViewModifier {
    @ThemedPalette private var palette

    func body(content: Content) -> some View {
        content.padding(.horizontal, MacLayout.rowTrailingGap).padding(.top, AstridTokens.Space.s8)
            .background(palette.bgPrimary)
    }
}
#endif
