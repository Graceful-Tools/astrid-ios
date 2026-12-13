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
    /// iPad's side panel, as a list's (ADEV-861): a row or card opens here, a second tap closes it.
    var selectedTaskForPanel: Binding<Task?> = .constant(nil)
    /// Tells the iPad container whether a list or a board is showing, so the panel docks beside
    /// the list or opens beside the card as it does for a list.
    var onViewModeChange: ((HeaderToggleSegment) -> Void)?

    @Environment(\.usesSplitLayout) private var usesSplitLayout
    @StateObject private var projectService = ProjectService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var taskService = TaskService.shared
    @StateObject private var boardRows = ProjectBoardRowsService.shared
    @ThemedPalette private var palette
    @State private var doneSince: DoneSince = .default
    @State private var dropError: String?
    /// A list picked in the composer's menu, for this visit; nil follows the core's choice.
    @State private var composerListId: String?
    /// The board's leading column, so a swipe right at the first one opens the sidebar (ADEV-872).
    @State private var visibleColumnId: String?

    private var project: Project? { projectService.projects.first { $0.id == projectId } }
    /// The person's saved mode and sort, kept on the server with the board rows (ADEV-766).
    private var viewMode: String { boardRows.viewMode(projectId: projectId) }
    private var sortBy: String? { boardRows.sortBy(projectId: projectId) }
    private var viewSegment: HeaderToggleSegment { viewMode == ProjectViewMode.board ? .board : .list }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top) { header }
                // List view's composer (ADEV-765); the board adds from each column's footer.
                .safeAreaInset(edge: .bottom) {
                    if viewMode != ProjectViewMode.board { composer }
                }
                .background(palette.bgPrimary)
            .navigationBarHidden(true)
            .navigationDestination(for: String.self) { taskId in
                if let task = taskService.tasksById[taskId] {
                    TaskDetailViewNew(task: task, isReadOnly: false)
                }
            }
            // A board card, a subtask row and a parent link open through TaskPresenter; on iPhone
            // only a stack that presents it pushes anything (ADEV-851: a tapped card did nothing).
            .withTaskPresentation()
        }
        .onAppear {
            doneSince = DoneSince.load(listId: doneSinceKey, userId: AuthManager.shared.userId)
            onViewModeChange?(viewSegment)
        }
        .onChange(of: viewMode) { _, _ in onViewModeChange?(viewSegment) }
        .onChange(of: doneSince) { _, since in
            since.save(listId: doneSinceKey, userId: AuthManager.shared.userId)
        }
        .alert(NSLocalizedString("messages.error", comment: ""), isPresented: Binding(
            get: { dropError != nil }, set: { if !$0 { dropError = nil } })) {
            Button(NSLocalizedString("actions.ok", comment: ""), role: .cancel) {}
        } message: {
            Text(verbatim: dropError ?? "")
        }
        .task(id: projectId) {
            composerListId = nil
            await boardRows.load(projectId: projectId)
        }
        .accessibilityIdentifier("projectView.\(projectId)")
    }

    /// A list's floating header (ADEV-869): the same bar, the hamburger over the checkboxes, and on
    /// iPad the same full-screen button beside the list/board switch.
    private var header: some View {
        HStack(spacing: .zero) {
            let menuPadding = RowTextColumn.centeringInLeadingColumn(width: HamburgerMenuIcon.size)
            if onMenuTap != nil {
                // The glyph only; the tap area over the header's corner is the list's (ADEV-872).
                HamburgerMenuIcon()
                    .padding(.leading, menuPadding.leading)
                    .padding(.trailing, menuPadding.trailing)
            }
            Text(verbatim: project?.name ?? "")
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)
                .padding(.leading, onMenuTap == nil ? Theme.spacing16 : 0)
            Spacer(minLength: 0)
            HStack(spacing: Theme.spacing16) {
                // The list/board switch a list has, without messages: a project has no chat of its own.
                ViewModeRotatorButton(mode: Binding(
                    get: { viewSegment },
                    set: { chooseMode($0 == .board ? ProjectViewMode.board : ProjectViewMode.list) }),
                    hasBoard: true, includesMessages: false)
                if usesSplitLayout, iPadPaneLayout.offersFullScreen(viewMode: viewSegment) {
                    BoardFullScreenButton()
                }
                sortMenu
            }
        }
        .padding(.trailing, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
        .floatingHeaderChrome()
        .hamburgerTapTarget(onMenuTap)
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
            // Drawn like the list header's buttons (ADEV-869).
            Image(systemName: "arrow.up.arrow.down")
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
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
                            row(task)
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

    /// A list-view row. On iPad it opens the side panel as a list's row does, outlined while its
    /// task is open; on iPhone it pushes the detail.
    @ViewBuilder
    private func row(_ task: Task) -> some View {
        if usesSplitLayout {
            TaskRowView(task: task, onToggle: { toggle(task) },
                        isSelected: DetailPanelChrome.rowIsOutlined(
                            taskId: task.id, panelSelectionId: selectedTaskForPanel.wrappedValue?.id,
                            returningTaskId: nil),
                        compactMode: true,
                        viewingProjectId: projectId)
                .contentShape(Rectangle())
                .onTapGesture { open(task) }
        } else {
            NavigationLink(value: task.id) {
                TaskRowView(task: task, onToggle: { toggle(task) }, viewingProjectId: projectId)
            }
        }
    }

    /// What a row or card tap does: the one rule a list's rows and cards use (ADEV-861).
    private func open(_ task: Task) {
        let outcome = DetailPanelTap.outcome(current: selectedTaskForPanel.wrappedValue?.id,
                                             tapped: task.id, splitLayout: usesSplitLayout,
                                             forcePush: false)
        if outcome == .push {
            TaskPresenter.shared.showTask(task)
        } else {
            // The cached task, not the chip-carrying copy the arrangement drew.
            let held = taskService.tasksById[task.id] ?? task
            selectedTaskForPanel.wrappedValue = DetailPanelTap.selection(after: outcome, tapped: held)
        }
    }

    /// The board view (ADEV-751): the project's columns, one page per column on a phone and side by
    /// side on a wide iPad, as a list's board. Each column's "+ Add task" adds to `newTaskList`.
    private func boardContent(_ view: ProjectViewRule.View) -> some View {
        GeometryReader { geo in
            let columnsVisible = boardColumnsVisible(availableWidth: geo.size.width)
            let columnWidth = geo.size.width / CGFloat(columnsVisible)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: .zero) {
                    ForEach(view.columns) { column in
                        BoardColumnView(
                            column: column.column,
                            tasks: column.tasks,
                            // The footer adds to where a new task goes (ADEV-765).
                            selectedList: newTaskList,
                            conveysSelectedList: false,
                            onDropAt: { payload, index in drop(payload, onto: column, at: index, in: view) },
                            onOpenCard: { task in open(task) },
                            selectedTaskId: selectedTaskForPanel.wrappedValue?.id,
                            doneSince: $doneSince,
                            // Sorted by List, a section per list inside the column (ADEV-763).
                            sections: BoardColumnSections.sections(of: column))
                        .padding(.horizontal, AstridTokens.Layout.Comfortable.boardColumnGap / 2)
                        .frame(width: columnWidth)
                        .id(column.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, Theme.spacing8)
            }
            .modifier(BoardScrollSnapModifier(multiColumn: columnsVisible > 1))
            .scrollPosition(id: $visibleColumnId)
            // A list's board swipe: right at the first column opens the sidebar (ADEV-872).
            .boardSidebarSwipe(atFirstColumn: boardIsAtFirstColumn(visible: visibleColumnId,
                                                                   firstColumnId: view.columns.first?.id),
                               onOpenSidebar: onMenuTap)
        }
        .accessibilityIdentifier("projectView.board")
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

    // MARK: - Where a new task goes (ADEV-765, spec rule 7)

    /// The project's lists, in board order: what the composer's list menu offers.
    private var projectLists: [TaskList] {
        let byId = Dictionary(listService.lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return boardRows.rowIds(projectId: projectId).compactMap { byId[$0] }
    }

    /// The list a new task joins: the one picked in the composer while it is still the project's,
    /// else the core's choice from the saved filter and default list.
    private var newTaskList: TaskList? {
        let lists = projectLists
        if let picked = composerListId, let list = lists.first(where: { $0.id == picked }) { return list }
        do {
            let id = try ProjectViewRule.newTaskListId(
                projectId: projectId, savedListIds: boardRows.answers[projectId]?.savedListIds,
                lists: listService.lists, filterInLists: boardRows.filterInLists(projectId: projectId),
                defaultListId: boardRows.defaultListId(projectId: projectId))
            return listService.lists.first { $0.id == id }
        } catch {
            AppLog.debug("❌ [ProjectTasksView] projectViewNewTask failed: \(error)")
            return nil
        }
    }

    /// The quick-add bar, with where the task goes and the list menu to send it elsewhere.
    @ViewBuilder
    private var composer: some View {
        if let target = newTaskList {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Menu {
                    Picker(NSLocalizedString("project_view.add_to_list", comment: ""), selection: Binding(
                        get: { target.id }, set: { composerListId = $0 })) {
                        ForEach(projectLists) { list in
                            Text(verbatim: list.name).tag(list.id)
                        }
                    }
                } label: {
                    HStack(spacing: Theme.spacing4) {
                        Text(String(format: NSLocalizedString("project_view.adding_to", comment: ""), target.name))
                        Image(systemName: "chevron.down")
                    }
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textSecondary)
                }
                .padding(.horizontal, Theme.spacing16)
                .accessibilityIdentifier("projectView.composerList")
                QuickAddTaskView(selectedList: target)
            }
            .padding(.bottom, Theme.spacing8)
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
                defaultListId: boardRows.defaultListId(projectId: projectId),
                customStates: project?.customStates, currentUserId: AuthManager.shared.userId,
                wide: false, now: Date())
        } catch {
            AppLog.debug("❌ [ProjectTasksView] projectView failed: \(error)")
            return nil
        }
    }

    private func chooseMode(_ mode: String) {
        _Concurrency.Task { await boardRows.saveViewMode(mode, projectId: projectId) }
    }

    private func choose(_ value: String) {
        _Concurrency.Task { await boardRows.saveSort(value, projectId: projectId) }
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
