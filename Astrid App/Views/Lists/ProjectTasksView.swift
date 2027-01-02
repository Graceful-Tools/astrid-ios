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
    @ObservedObject private var filteredLineVisibility = FilteredLineVisibility.shared
    @ThemedPalette private var palette
    @State private var doneSince: DoneSince = .default
    @State private var dropError: String?
    @State private var showingSettings = false
    @State private var showingSortFilters = false
    /// The list picked in the quick-add sheet (ADEV-927); nil follows the project's default list.
    @State private var pickedListId: String?
    /// Several tasks selected by touch, one selection for the list view and the board (ADEV-1439).
    @State private var touchSelection = TouchSelection()

    private var project: Project? { projectService.projects.first { $0.id == projectId } }
    /// The person's saved mode and sort, kept on the server with the board rows (ADEV-766).
    private var viewMode: String { boardRows.viewMode(projectId: projectId) }
    private var sortBy: String? { boardRows.sortBy(projectId: projectId) }
    /// The saved sort and filters, in the list's shape the core reads them from (ADEV-1440).
    private var savedView: TaskList { boardRows.savedView(projectId: projectId, sortBy: sortBy) }
    private var viewSegment: HeaderToggleSegment { viewMode == ProjectViewMode.board ? .board : .list }

    var body: some View {
        NavigationStack {
            let view = arranged
            let touch = touchScope(view)
            content(view, touch: touch)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top) {
                    VStack(spacing: .zero) {
                        header
                        filteredLine
                    }
                }
                // List view's composer (ADEV-765); the board adds from each column's footer. The
                // selection bar takes the place of either (ADEV-1439).
                .safeAreaInset(edge: .bottom) {
                    TouchSelectionFooter(scope: touch) {
                        if viewMode != ProjectViewMode.board { composer }
                    }
                }
                .touchSelectionHost(touch)
                .background(palette.bgPrimary)
                // A list's swipe to open the sidebar (ADEV-931); the board has its own.
                .listSidebarSwipe(isBoardMode: viewMode == ProjectViewMode.board, onOpenSidebar: onMenuTap)
                // Inside the stack, as a list's (ADEV-963).
                .ignoresFloatingKeyboard()
            .navigationBarHidden(true)
            .navigationDestination(for: String.self) { taskId in
                if let task = taskService.tasksById[taskId] {
                    TaskDetailViewNew(task: task, isReadOnly: false)
                        .ignoresFloatingKeyboard()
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
            await boardRows.load(projectId: projectId)
        }
        .sheet(isPresented: $showingSettings) {
            if let project {
                ProjectSettingsSheet(project: project, onLeft: {
                    // Closed from here: the sheet's own content went with the project (ADEV-1679).
                    showingSettings = false
                    ListPresenter.shared.showMyTasks()
                })
            }
        }
        // A container, so the identifier is its own and not written over every control inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectView.\(projectId)")
    }

    /// A list's floating header (ADEV-869), the one `SurfaceHeader` (ADEV-955).
    private var header: some View {
        SurfaceHeader(showsMenu: onMenuTap != nil, onMenuTap: onMenuTap) {
            Text(verbatim: project?.name ?? "")
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)
        } actions: {
            // Core's controls in core's order (ADEV-958), each drawn as iOS's own button.
            ForEach(headerControls, id: \.self) { headerControl($0) }
        }
    }

    /// Which controls the project header draws: astrid-core's `surfaceHeader` answer, in its order.
    private var headerControls: [SurfaceHeaderPlan.ProjectControl] {
        let canManage = project.map {
            ListProjectControl.offersEdit(of: $0, userId: AuthManager.shared.userId, offered: ListProjectControl.isOffered)
        } ?? false
        return SurfaceHeaderPlan.projectHeader(
            canManage: canManage, onBoard: viewSegment == .board,
            wide: usesSplitLayout,
            // Project settings, where a list's header has List Settings (ADEV-915).
            settingsOffered: ProjectSettings.showsGear(project: project, offered: ListProjectControl.isOffered))
    }

    @ViewBuilder
    private func headerControl(_ control: SurfaceHeaderPlan.ProjectControl) -> some View {
        switch control {
        case .viewSwitch:
            // The list/board switch a list has, without messages: a project has no chat of its own.
            ViewModeRotatorButton(mode: Binding(
                get: { viewSegment },
                set: { chooseMode($0 == .board ? ProjectViewMode.board : ProjectViewMode.list) }),
                hasBoard: true, includesMessages: false)
        case .sort:
            sortFiltersButton
        case .settings:
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(Theme.Typography.headline())
                    .foregroundColor(palette.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("project_mode.settings_title", comment: ""))
            .accessibilityIdentifier("projectView.settings")
        }
    }

    /// Which filters are on, under the header, as a list's (ADEV-1708).
    @ViewBuilder
    private var filteredLine: some View {
        let onBoard = viewSegment == .board
        let place = FilteredLineVisibility.Place.project(projectId, view: savedView,
                                                         isLoaded: boardRows.isViewLoaded(projectId))
        if filteredLineVisibility.shows(place),
           let line = FilteredLineRule.project(projectId, view: savedView, onBoard: onBoard,
                                               lists: listService.lists, projects: projectService.projects) {
            FilteredLineBar(line: line, onOpen: { showingSortFilters = true },
                            onHide: { filteredLineVisibility.hide(place, remember: line.hide.remember) }) {
                _Concurrency.Task { await boardRows.clearFilters(projectId: projectId, onBoard: onBoard) }
            }
            .underSurfaceHeader()
        }
    }

    /// Opens the project's Sort & Filters (ADEV-1440). It looks the same whether or not filters hide
    /// tasks, as a list's settings button does (ADEV-1165).
    private var sortFiltersButton: some View {
        Button {
            showingSortFilters = true
        } label: {
            // Drawn like the list header's buttons (ADEV-869).
            Image(systemName: "arrow.up.arrow.down")
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NSLocalizedString("lists.sort_and_filters", comment: ""))
        .accessibilityIdentifier("projectView.sort")
        .sheet(isPresented: $showingSortFilters) { ProjectSortFiltersSheet(projectId: projectId) }
    }

    /// What the view is showing, as the selection bar acts on it.
    private func touchScope(_ view: ProjectViewRule.View?) -> TouchSelectionScope {
        let shown = view?.viewMode == ProjectViewMode.board
            ? view?.columns.flatMap { BoardColumnView.kept($0.tasks, in: $0.column, since: doneSince) }
            : view?.sections.flatMap(\.tasks)
        return TouchSelectionScope(touchSelection, shown: shown ?? [], held: taskService.tasksById)
    }

    @ViewBuilder
    private func content(_ view: ProjectViewRule.View?, touch: TouchSelectionScope) -> some View {
        if let view, view.viewMode == ProjectViewMode.board {
            boardContent(view, touch: touch)
        } else if let view, view.sections.allSatisfy({ $0.tasks.isEmpty }) {
            // A scroll so the empty project can still be pulled, as a list's empty state (ADEV-935).
            GeometryReader { proxy in
                ScrollView {
                    Text(EmptyListCopy.project(project, canAdd: addsTo != nil, filtered: filtersHideEverything))
                        .foregroundColor(palette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .modifier(ConditionalRefreshable(action: pageRefresh))
            }
        } else if let view {
            List {
                ForEach(view.sections) { section in
                    Section {
                        ForEach(Array(section.tasks.enumerated()), id: \.element.id) { index, task in
                            row(task, touch: touch)
                                // A list view's row, inset and backed as a list's (ADEV-900).
                                .taskListRowChrome(isFirst: index == 0, background: palette.bgPrimary)
                        }
                    } header: {
                        if let title = section.title { Text(verbatim: title) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .modifier(ConditionalRefreshable(action: pageRefresh))
        } else {
            Spacer()
        }
    }

    /// A list-view row, as a list's (ADEV-900): on iPad it opens the side panel, outlined while its
    /// task is open; on iPhone the same tap pushes the detail. No NavigationLink, whose disclosure
    /// chevron a list's rows never have.
    private func row(_ task: Task, touch: TouchSelectionScope) -> some View {
        TaskRowView(task: task, onToggle: { toggle(task) },
                    isSelected: touch.contains(task.id) || DetailPanelChrome.rowIsOutlined(
                        taskId: task.id, panelSelectionId: selectedTaskForPanel.wrappedValue?.id,
                        returningTaskId: nil),
                    compactMode: usesSplitLayout,  // Truncate in the split layout, as a list does
                    viewingProjectId: projectId,
                    longPressSelects: true)
            .contentShape(Rectangle())
            .touchSelectable(task.id, in: touch) { open(task) }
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
    /// side on a wide iPad, as a list's board. Each column's "+ Add task" adds to `quickAdd`'s list.
    ///
    /// The list board's own scroller (ADEV-874): the haptic on each column snap, opening on Inbox,
    /// the scroll to the open task's column, the room beside the iPad panel, the drag auto-advance
    /// and the sidebar swipe at the first column (ADEV-872).
    private func boardContent(_ view: ProjectViewRule.View, touch: TouchSelectionScope) -> some View {
        let byId = Dictionary(view.columns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // The same answer the list composer reads (ADEV-927, ADEV-933): one pick holds across both views.
        let quickAdd = quickAdd
        let lists = listService.lists
        return PagedBoard(columns: view.columns.map(\.column),
                          selectedTaskId: selectedTaskForPanel.wrappedValue?.id,
                          columnOf: { taskId in view.columns.first { $0.tasks.contains { $0.id == taskId } }?.id },
                          onOpenSidebar: onMenuTap) { boardColumn, onDragMoved in
            if let column = byId[boardColumn.id] {
                BoardColumnView(
                    column: column.column,
                    tasks: column.tasks,
                    // The footer adds to where a new task goes (ADEV-765), or the picked list.
                    selectedList: quickAdd?.list(in: lists),
                    conveysSelectedList: false,
                    onDropAt: { payload, index in drop(payload, onto: column, at: index, in: view) },
                    onOpenCard: { task in open(task) },
                    selectedTaskId: selectedTaskForPanel.wrappedValue?.id,
                    onDragMoved: onDragMoved,
                    // Each column's card scroll owns the pull, as on a list's board (ADEV-935).
                    onRefresh: columnRefresh,
                    doneSince: $doneSince,
                    // Sorted by List, a section per list inside the column (ADEV-763).
                    sections: BoardColumnSections.sections(of: column),
                    listChoices: quickAdd?.listRow(lists: lists) ?? [],
                    onChooseList: { pickedListId = $0 },
                    touch: touch)
            }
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

    /// The core's quick-add answer (ADEV-933): the list a new task joins — the List row's pick,
    /// else the saved filter's list, else the default — and the lists that row offers.
    private var quickAdd: ProjectViewRule.NewTask? {
        do {
            return try ProjectViewRule.newTask(
                projectId: projectId, savedListIds: boardRows.answers[projectId]?.savedListIds,
                lists: listService.lists, pickedListId: pickedListId,
                filterInLists: boardRows.filterInLists(projectId: projectId),
                defaultListId: boardRows.defaultListId(projectId: projectId))
        } catch {
            AppLog.debug("❌ [ProjectTasksView] projectViewNewTask failed: \(error)")
            return nil
        }
    }

    /// The list the quick-add bar adds to and the List row's choices, or nil where the composer's
    /// gate does not let this person add (ADEV-962). The bar and the empty project's words both
    /// ask it (ADEV-1535).
    private var addsTo: (list: TaskList, choices: [TaskList])? {
        let lists = listService.lists
        guard let quickAdd, let target = quickAdd.list(in: lists) else { return nil }
        let choices = quickAdd.listRow(lists: lists)
        return ComposerRule.viewerMayAdd(on: target, choosingFrom: choices) ? (target, choices) : nil
    }

    /// A list's quick-add bar, nothing more over it (ADEV-900). The task goes to the project's
    /// default list, chosen in the project's settings (BoardRowsEditor), unless another of the
    /// project's lists is picked in the bar's List / Who / Priority sheet (ADEV-927).
    @ViewBuilder
    private var composer: some View {
        if let addsTo {
            QuickAddTaskView(selectedList: addsTo.list, surface: .project, listChoices: addsTo.choices,
                             onChooseList: { pickedListId = $0 })
        }
    }

    /// Done's window, kept per project as a list keeps its own.
    private var doneSinceKey: String { "project:\(projectId)" }

    /// The core's arrangement of the project, or nil when it could not answer.
    private var arranged: ProjectViewRule.View? {
        do {
            return try ProjectViewRule.build(
                projectId: projectId,
                savedListIds: boardRows.answers[projectId]?.savedListIds,
                lists: listService.lists, tasks: taskService.tasks, view: savedView, viewMode: viewMode,
                defaultListId: boardRows.defaultListId(projectId: projectId),
                customStates: BoardColumnStates.of(projectId: projectId, projects: ProjectService.shared.projects,
                                                   lists: listService.lists),
                currentUserId: AuthManager.shared.userId,
                wide: false, now: Date())
        } catch {
            AppLog.debug("❌ [ProjectTasksView] projectView failed: \(error)")
            return nil
        }
    }

    /// Whether an empty list view is the filters' doing (ADEV-1520).
    private var filtersHideEverything: Bool {
        ProjectViewRule.filtersHideEverything(
            projectId: projectId, savedListIds: boardRows.answers[projectId]?.savedListIds, view: savedView,
            lists: listService.lists, tasks: taskService.tasks, currentUserId: AuthManager.shared.userId, now: Date())
    }

    // MARK: - Pull to refresh (ADEV-935)

    /// Where the pull lives: the page in list view, each column on the board, as on a list.
    private var pullToRefreshHost: PullToRefreshHost { .forProject(viewMode: viewMode) }
    private var pageRefresh: (() async -> Void)? {
        pullToRefreshHost.pageIsRefreshable ? { await refreshFromPull() } : nil
    }
    private var columnRefresh: (() async -> Void)? {
        pullToRefreshHost.columnsAreRefreshable ? { await refreshFromPull() } : nil
    }

    /// A list's pull, then the project's own rows and saved view, which the sync pass does not bring.
    private func refreshFromPull() async {
        await PullToRefresh.run()
        await boardRows.load(projectId: projectId)
        filteredLineVisibility.peek()
    }

    private func chooseMode(_ mode: String) {
        _Concurrency.Task { await boardRows.saveViewMode(mode, projectId: projectId) }
    }

    private func toggle(_ task: Task) {
        // The cached task, not the chip-carrying copy: completion goes through the one door.
        AppActions.toggleCompleted(taskService.tasksById[task.id] ?? task)
    }
}
#endif
