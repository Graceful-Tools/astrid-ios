//  ProjectTasksView.swift
//  iPhone/iPad: a project opened from the sidebar (ADEV-711; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`, core ADEV-709). It opens like a list whose tasks are the tasks of
//  the project's lists: list view, the automatic sort, each row carrying its lists as chips. Sorted
//  by List, the tasks come in sections, one per list.
//
//  The arrangement is the core's (`ProjectViewRule`); this view only draws it. The sort is kept per
//  project on this device until the server holds a person's project view (web ADEV-710).

#if os(iOS)
import SwiftUI

struct ProjectTasksView: View {
    let projectId: String
    var onMenuTap: (() -> Void)?

    @StateObject private var projectService = ProjectService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var taskService = TaskService.shared
    @StateObject private var boardRows = ProjectBoardRowsService.shared
    @ThemedPalette private var palette
    @State private var sortBy: String?

    private var project: Project? { projectService.projects.first { $0.id == projectId } }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top) { header.background(palette.bgPrimary) }
                .background(palette.bgPrimary)
            .navigationBarHidden(true)
            .navigationDestination(for: String.self) { taskId in
                if let task = taskService.tasksById[taskId] {
                    TaskDetailViewNew(task: task, isReadOnly: false)
                }
            }
        }
        .onAppear { sortBy = ProjectViewSort.saved(projectId: projectId) }
        .task(id: projectId) { await boardRows.load(projectId: projectId) }
        .accessibilityIdentifier("projectView.\(projectId)")
    }

    private var header: some View {
        HStack(spacing: Theme.spacing8) {
            if let onMenuTap {
                Button(action: onMenuTap) { HamburgerMenuIcon() }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NSLocalizedString("navigation.lists", comment: ""))
            }
            Text(verbatim: project?.name ?? "")
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            sortMenu
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
    }

    private var sortMenu: some View {
        Menu {
            Picker(NSLocalizedString("lists.sort_by", comment: ""), selection: Binding(
                get: { sortBy ?? ProjectViewSort.automatic },
                set: { choose($0) })) {
                ForEach(ProjectViewSort.options, id: \.value) { option in
                    Text(NSLocalizedString(option.labelKey, comment: "")).tag(option.value)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .foregroundColor(palette.textSecondary)
        }
        .accessibilityLabel(NSLocalizedString("lists.sort_by", comment: ""))
        .accessibilityIdentifier("projectView.sort")
    }

    @ViewBuilder
    private var content: some View {
        let view = arranged
        if let view, view.sections.allSatisfy({ $0.tasks.isEmpty }) {
            Text(NSLocalizedString("projects.view_empty", comment: ""))
                .foregroundColor(palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let view {
            List {
                ForEach(view.sections) { section in
                    Section {
                        ForEach(section.tasks) { task in
                            NavigationLink(value: task.id) {
                                TaskRowView(task: task, onToggle: { toggle(task) })
                            }
                            .listRowBackground(palette.bgPrimary)
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        if let title = section.title { Text(verbatim: title) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        } else {
            Spacer()
        }
    }

    /// The core's arrangement of the project, or nil when it could not answer.
    private var arranged: ProjectViewRule.View? {
        var view = TaskList(id: "project-view", name: "")
        view.sortBy = sortBy
        do {
            return try ProjectViewRule.build(
                projectId: projectId,
                savedListIds: boardRows.answers[projectId]?.savedListIds,
                lists: listService.lists, tasks: taskService.tasks, view: view,
                customStates: project?.customStates, currentUserId: AuthManager.shared.userId,
                wide: false, now: Date())
        } catch {
            AppLog.debug("❌ [ProjectTasksView] projectView failed: \(error)")
            return nil
        }
    }

    private func choose(_ value: String) {
        let stored = value == ProjectViewSort.automatic ? nil : value
        sortBy = stored
        ProjectViewSort.save(stored, projectId: projectId)
    }

    private func toggle(_ task: Task) {
        // The cached task, not the chip-carrying copy: completion goes through the one door.
        let held = taskService.tasksById[task.id] ?? task
        _Concurrency.Task {
            _ = try? await taskService.completeTask(id: held.id, completed: !held.completed, task: held)
        }
    }
}
#endif
