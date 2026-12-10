//  ProjectTasksView.swift
//  iPhone/iPad: a project opened from the sidebar (ADEV-711; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`, core ADEV-709). It opens like a list whose tasks are the tasks of
//  the project's lists: list view, the automatic sort, each row carrying its lists as chips. Sorted
//  by List, the tasks come in sections, one per list.
//
//  The arrangement is the core's (`ProjectViewRule`); this view only draws it. The list/board switch
//  every list has turns it into a board of the project's columns, paged like a list's board
//  (ADEV-751). The view mode and sort are kept per project on this device until the server holds a
//  person's project view (web ADEV-710).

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
    @State private var viewMode = ProjectViewMode.list
    @State private var doneSince: DoneSince = .default
    @State private var dropError: String?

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
        .onAppear {
            sortBy = ProjectViewSort.saved(projectId: projectId)
            viewMode = ProjectViewMode.saved(projectId: projectId)
            doneSince = DoneSince.load(listId: doneSinceKey, userId: AuthManager.shared.userId)
        }
        .onChange(of: doneSince) { _, since in
            since.save(listId: doneSinceKey, userId: AuthManager.shared.userId)
        }
        .alert(NSLocalizedString("messages.error", comment: ""), isPresented: Binding(
            get: { dropError != nil }, set: { if !$0 { dropError = nil } })) {
            Button(NSLocalizedString("actions.ok", comment: ""), role: .cancel) {}
        } message: {
            Text(verbatim: dropError ?? "")
        }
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
            // The list/board switch a list has, without messages: a project has no chat of its own.
            ViewModeRotatorButton(mode: Binding(
                get: { viewMode == ProjectViewMode.board ? .board : .list },
                set: { chooseMode($0 == .board ? ProjectViewMode.board : ProjectViewMode.list) }),
                hasBoard: true, includesMessages: false)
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
        if let view, view.viewMode == ProjectViewMode.board {
            boardContent(view)
        } else if let view, view.sections.allSatisfy({ $0.tasks.isEmpty }) {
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

    /// The board view (ADEV-751): the project's columns, one page per column on a phone and side by
    /// side on a wide iPad, as a list's board. No "+ Add task" footer yet: where a new task goes in a
    /// project is the composer's slice of ADEV-751.
    private func boardContent(_ view: ProjectViewRule.View) -> some View {
        GeometryReader { geo in
            let columnsVisible = boardColumnsVisible(availableWidth: geo.size.width)
            let columnWidth = geo.size.width / CGFloat(columnsVisible)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: .zero) {
                    ForEach(boardColumns(view)) { column in
                        BoardColumnView(
                            column: column.column,
                            tasks: column.tasks,
                            selectedList: nil,
                            onDropAt: { payload, index in drop(payload, onto: column, at: index, in: view) },
                            onOpenCard: { task in TaskPresenter.shared.showTask(task) },
                            doneSince: $doneSince)
                        .padding(.horizontal, AstridTokens.Layout.Comfortable.boardColumnGap / 2)
                        .frame(width: columnWidth)
                        .id(column.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, Theme.spacing8)
            }
            .modifier(BoardScrollSnapModifier(multiColumn: columnsVisible > 1))
        }
        .accessibilityIdentifier("projectView.board")
    }

    /// The columns the board draws. Sorted by List, a card in two lists is in two sections; until a
    /// column draws its sections (follow-up to ADEV-751), it shows each card once, in list order,
    /// and a drop there only moves the column.
    private func boardColumns(_ view: ProjectViewRule.View) -> [ProjectViewRule.BoardColumn] {
        guard view.grouped else { return view.columns }
        return view.columns.map { column in
            var seen = Set<String>()
            let once = column.tasks.filter { seen.insert($0.id).inserted }
            return ProjectViewRule.BoardColumn(
                column: column.column,
                sections: [ProjectViewRule.Section(listId: nil, title: nil, tasks: once)])
        }
    }

    /// What a drop writes (spec rule 6, `ProjectBoardDrop`), through the board's own doors. Into
    /// Waiting the core may ask what the task waits for; the presenter asks and drops it again.
    private func drop(_ payload: BoardCardPayload, onto column: ProjectViewRule.BoardColumn,
                      at index: Int, in view: ProjectViewRule.View) {
        guard let task = taskService.tasksById[payload.taskId] else { return }
        let from = view.columns.first { $0.tasks.contains { $0.id == task.id } }?.id
        let plan = ProjectBoardDrop.plan(task: task, from: from, onto: column, at: index)
        guard plan != .none else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        _Concurrency.Task {
            do {
                try await WaitingPromptPresenter.shared.move(task) { wait in
                    switch plan {
                    case .none:
                        return
                    case .status(let columnId):
                        try await taskService.moveToBoardColumn(taskId: task.id, columnId: columnId, wait: wait)
                    case .reorder(let columnId, let listId, let slot):
                        try await taskService.dropOnBoard(taskId: task.id, columnId: columnId,
                                                          listId: listId, index: slot, wait: wait)
                    }
                }
            } catch {
                await MainActor.run { dropError = error.localizedDescription }
            }
        }
    }

    /// Done's window, kept per project as a list keeps its own.
    private var doneSinceKey: String { "project:\(projectId)" }

    /// The core's arrangement of the project, or nil when it could not answer.
    private var arranged: ProjectViewRule.View? {
        var view = TaskList(id: "project-view", name: "")
        view.sortBy = sortBy
        do {
            return try ProjectViewRule.build(
                projectId: projectId,
                savedListIds: boardRows.answers[projectId]?.savedListIds,
                lists: listService.lists, tasks: taskService.tasks, view: view, viewMode: viewMode,
                customStates: project?.customStates, currentUserId: AuthManager.shared.userId,
                wide: false, now: Date())
        } catch {
            AppLog.debug("❌ [ProjectTasksView] projectView failed: \(error)")
            return nil
        }
    }

    private func chooseMode(_ mode: String) {
        viewMode = mode
        ProjectViewMode.save(mode, projectId: projectId)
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
