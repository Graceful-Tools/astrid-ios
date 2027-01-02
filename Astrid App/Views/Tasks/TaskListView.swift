import SwiftUI

struct TaskListView: View {
    @Environment(\.colorScheme) var colorScheme
    @ThemedPalette private var palette
    @Environment(\.usesSplitLayout) private var usesSplitLayout
    @AppStorage("themeMode") private var themeMode: String = "ocean"
    @StateObject private var taskService = TaskService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var syncManager = SyncManager.shared

    @Binding var selectedListId: String?
    @Binding var isViewingFromFeatured: Bool
    @Binding var featuredList: TaskList?  // The featured list data
    @Binding var searchText: String  // Search text from sidebar
    @Binding var selectedTaskForPanel: Task?  // For iPad side panel presentation
    var forcePushNavigation: Bool = false  // When true, use iPhone-style push even on iPad
    var onMenuTap: (() -> Void)?
    /// Reports the rotator's current view to a container that lays out panes around this one
    /// (iPad, Task a34d0163). One-way on purpose: the mode belongs to this view, the container
    /// only needs to know whether it is drawing a list or a board.
    var onViewModeChange: ((HeaderToggleSegment) -> Void)?
    /// True when the container shows list messages in their own pane beside this one, so the
    /// rotator must not offer messages as a view that replaces the list (a34d0163).
    var messagesArePinnedBeside: Bool = false

    @State private var isCopyingList = false
    @State private var showingListSettings = false
    @State private var showingMyTasksFilter = false
    @State private var taskToNavigateTo: Task?
    /// iPhone: the row the pushed details zoom out of, and the row they just closed back into,
    /// which wears the selection outline for one `motion.panel` (AITD-609).
    @Namespace private var detailZoomNamespace
    @State private var zoomSourceTaskId: String?
    @State private var returningTaskId: String?
    @State private var taskToShowInSheet: Task?  // For iPad modal presentation
    @State private var featuredListTasks: [Task] = []  // Tasks for featured public list
    @State private var isLoadingFeaturedTasks = false
    @State private var featuredLoadFailed = false
    @State private var showingCopySheet = false
    @State private var taskToCopy: Task?
    @State private var touchSelection = TouchSelection()  // several tasks selected by touch (ADEV-750)

    // MARK: Re-nesting by drag (shared rules live in DragNesting)

    /// Three separate drop targets, each with its own hover state, matching the Mac
    /// (task 4eb92ce1). iOS used to infer which of the three you meant from WHERE in the row
    /// you let go, which gave one highlight for three different outcomes — you could not see
    /// whether you were about to nest, promote, or outdent until it had already happened.
    ///
    /// Row currently under a drop: "nest under this one".
    @State private var dropTargetRowId: String?
    /// Row whose top insertion line is lit: "top level, here".
    @State private var insertionLineAboveId: String?
    /// Row whose leading band is lit: "out one level".
    @State private var outdentBandRowId: String?
    /// What is in flight. The line and the band exist ONLY while something is being dragged —
    /// they answer a drag, and with no drag there is no question. That is also what keeps them
    /// from sitting on top of every row swallowing taps, which is the trap iOS was avoiding by
    /// having no overlays at all.
    @State private var draggingTaskId: String?
    @State private var hasLoadedInitialData = false  // Prevent infinite .task loop
    @State private var rowsMemo = Memo<TaskListRowsKey, [Task]?>()  // see answeredRows (AITD-455)
    /// Which view the user picked from the unified List/Board/Messages
    /// rotator button. Defaults to `.list`; auto-flips to `.board` when
    /// the selected list has a project board attached (so the board
    /// renders by default while still letting the user rotate back to
    /// the list or forward to messages).
    @State private var taskViewMode: HeaderToggleSegment = .list
    @FocusState private var isSearchFieldFocused: Bool  // Keyboard focus for search header

    // My Tasks filter preferences (synced across devices via server)
    @StateObject private var myTasksPreferences = MyTasksPreferencesService.shared
    @ObservedObject private var filteredLineVisibility = FilteredLineVisibility.shared
    /// The search box, answered by astrid-core (AITD-459) — the same model the Mac uses.
    @StateObject private var search = TaskSearchModel()
    /// The list's rows, answered by astrid-core (AITD-460) — the same model the Mac uses.
    @StateObject private var listRows = ListRowsModel()

    // Effective theme - Auto resolves to Light or Dark based on time of day
    private var effectiveTheme: String {
        ThemeMode.resolvedName(themeMode, colorScheme: colorScheme)
    }

    init(
        selectedListId: Binding<String?> = .constant(nil),
        isViewingFromFeatured: Binding<Bool> = .constant(false),
        featuredList: Binding<TaskList?> = .constant(nil),
        searchText: Binding<String> = .constant(""),
        selectedTaskForPanel: Binding<Task?> = .constant(nil),
        forcePushNavigation: Bool = false,
        onMenuTap: (() -> Void)? = nil,
        onViewModeChange: ((HeaderToggleSegment) -> Void)? = nil,
        messagesArePinnedBeside: Bool = false
    ) {
        _selectedListId = selectedListId
        _isViewingFromFeatured = isViewingFromFeatured
        _featuredList = featuredList
        _searchText = searchText
        _selectedTaskForPanel = selectedTaskForPanel
        self.forcePushNavigation = forcePushNavigation
        self.onMenuTap = onMenuTap
        self.onViewModeChange = onViewModeChange
        self.messagesArePinnedBeside = messagesArePinnedBeside
    }

    private var selectedList: TaskList? {
        // If viewing from featured, use the featured list data
        if isViewingFromFeatured, let featured = featuredList {
            return featured
        }

        // Otherwise look it up in user's lists
        guard let listId = selectedListId else { return nil }
        return listService.lists.first { $0.id == listId }
    }

    /// Determine if user can add tasks (show quick add and + button)
    private var shouldShowQuickAdd: Bool {
        // No quick add in search mode
        if selectedListId == "search" {
            return false
        }

        // My Tasks and no list selected always allow adding tasks
        if selectedListId == "my-tasks" || selectedListId == nil {
            return true
        }

        // The deployment's Bugs & Feedback list allows anyone to add tasks, even before it loads.
        let feedbackListId = ServerCapabilityService.shared.capabilities.brand.feedbackListId
        if let feedbackListId, selectedListId == feedbackListId { return true }

        guard let list = selectedList else { return false }

        // The core composer's gate (ADEV-962), the same model the quick add draws from.
        return ComposerRule.mayAdd(on: list, currentUserId: AuthManager.shared.userId,
                                   feedbackListId: feedbackListId)
    }

    /// Any member can open list settings (sort/filter/leave) — `ListPermissions` decides (ADEV-955).
    private var canShowListSettings: Bool {
        guard let list = selectedList else { return false }
        return ListPermissions.canOpenSettings(list, userId: AuthManager.shared.userId)
    }

    private var hasMessages: Bool { ListPermissions.hasMessages(selectedList, userId: AuthManager.shared.userId) }

    /// Navigation title based on current view state
    private var navigationTitle: String {
        // If search is active, show search query
        if !searchText.isEmpty {
            let truncated = searchText.count > 20 ? String(searchText.prefix(20)) + "..." : searchText
            return String(format: NSLocalizedString("search.query_prefix", comment: ""), truncated)
        }

        // Otherwise show list name
        if selectedListId == "my-tasks" {
            let baseName = NSLocalizedString("navigation.my_tasks", comment: "")
            let filterText = getMyTasksFilterText()

            if !filterText.isEmpty {
                return "\(baseName) - \(filterText)"
            }
            return baseName
        }

        return selectedList?.name ?? NSLocalizedString("navigation.all_tasks", comment: "")
    }

    /// Get filter text for My Tasks (matching web implementation, including priority 0)
    private func getMyTasksFilterText() -> String {
        let prefs = myTasksPreferences.preferences
        let dueDate = prefs.filterDueDate ?? "all"
        let priority = prefs.filterPriority ?? []

        let hasDateFilter = dueDate != "all"
        let hasPriorityFilter = !priority.isEmpty

        // No filters active
        if !hasDateFilter && !hasPriorityFilter {
            return ""
        }

        // Get date filter text
        var dateText = ""
        if hasDateFilter {
            switch dueDate {
            case "today":
                dateText = NSLocalizedString("time.today", comment: "")
            case "this_week":
                dateText = NSLocalizedString("time.this_week", comment: "")
            case "this_month":
                dateText = NSLocalizedString("time.this_month", comment: "")
            case "overdue":
                dateText = NSLocalizedString("tasks.overdue", comment: "")
            case "no_date":
                dateText = NSLocalizedString("tasks.no_due_date", comment: "")
            default:
                dateText = ""
            }
        }

        // Get priority filter text (including priority 0 with ○ symbol)
        // If all 4 priorities are selected (0,1,2,3), treat as "no filter" since it includes everything
        var priorityText = ""
        let allPrioritiesSelected = Set(priority) == Set([0, 1, 2, 3])
        if hasPriorityFilter && !priority.isEmpty && !allPrioritiesSelected {
            // Sort priorities in descending order to show highest first
            let sortedPriorities = priority.sorted(by: >)

            // Convert priority numbers to symbols
            let priorityMarks = sortedPriorities.compactMap { p -> String? in
                switch p {
                case 3: return "!!!"
                case 2: return "!!"
                case 1: return "!"
                case 0: return "○"  // Priority 0 shows as ○
                default: return nil
                }
            }

            if !priorityMarks.isEmpty {
                priorityText = String(format: NSLocalizedString("tasks.priority_only", comment: ""), priorityMarks.joined(separator: " "))
            }
        }

        // Combine date and priority filters
        if !dateText.isEmpty && !priorityText.isEmpty {
            return "\(dateText) \(priorityText)"
        } else if !dateText.isEmpty {
            return dateText
        } else if !priorityText.isEmpty {
            return priorityText
        }

        return ""
    }

    /// Get priority color for iOS (matching web colors)
    private func getPriorityColor(_ priority: Int) -> Color {
        switch priority {
        case 3: return .red        // Highest priority
        case 2: return .orange     // High priority
        case 1: return .blue       // Medium priority
        case 0: return .gray       // Low/no priority (○)
        default: return .gray
        }
    }

    /// Navigation title view with colored priority indicators (including ○ for priority 0)
    private var navigationTitleView: some View {
        let title = navigationTitle
        let prefs = myTasksPreferences.preferences
        let priority = prefs.filterPriority ?? []

        // Only apply colors if we're on My Tasks and have priority filters with indicators
        if selectedListId == "my-tasks" && !priority.isEmpty && (title.contains("!") || title.contains("○")) {
            // Split the title into parts, coloring priority indicators
            return AnyView(
                HStack(spacing: 0) {
                    ForEach(splitTitleWithPriorities(title), id: \.0) { index, part, priorityLevel in
                        if let priorityLevel = priorityLevel {
                            // This is a priority indicator - apply color
                            Text(part)
                                .foregroundColor(getPriorityColor(priorityLevel))
                        } else {
                            // Regular text
                            Text(part)
                                .foregroundColor(palette.textPrimary)
                        }
                    }
                }
            )
        } else {
            // Default rendering without colors
            return AnyView(
                Text(title)
                    .foregroundColor(palette.textPrimary)
            )
        }
    }

    /// Split title into parts with priority levels for coloring (including ○ for priority 0)
    private func splitTitleWithPriorities(_ title: String) -> [(Int, String, Int?)] {
        var result: [(Int, String, Int?)] = []
        var index = 0

        // Pattern: match priority indicators (!!!, !!, !, ○)
        let pattern = "(!!!|!!|!|○)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return [(0, title, nil)]
        }

        let nsString = title as NSString
        let matches = regex.matches(in: title, range: NSRange(location: 0, length: nsString.length))

        var lastEnd = 0
        for match in matches {
            let matchRange = match.range

            // Add text before this match
            if matchRange.location > lastEnd {
                let beforeRange = NSRange(location: lastEnd, length: matchRange.location - lastEnd)
                let beforeText = nsString.substring(with: beforeRange)
                result.append((index, beforeText, nil))
                index += 1
            }

            // Add the priority indicator with its priority level
            let priorityText = nsString.substring(with: matchRange)
            let priorityLevel: Int
            switch priorityText {
            case "!!!": priorityLevel = 3
            case "!!": priorityLevel = 2
            case "!": priorityLevel = 1
            case "○": priorityLevel = 0
            default: priorityLevel = 0
            }
            result.append((index, priorityText, priorityLevel))
            index += 1

            lastEnd = matchRange.location + matchRange.length
        }

        // Add remaining text after last match
        if lastEnd < nsString.length {
            let remainingRange = NSRange(location: lastEnd, length: nsString.length - lastEnd)
            let remainingText = nsString.substring(with: remainingRange)
            result.append((index, remainingText, nil))
        }

        return result
    }

    /// Floating header with rounded corners (modern look)
    @ViewBuilder
    private var floatingHeader: some View {
        if selectedListId == "search" {
            searchHeader
        } else {
            standardHeader
        }
    }

    /// Search mode header with editable text field — the list's header with a field for a title
    /// (ADEV-955: it had its own background, shadow and a literal 22 pt inset).
    private var searchHeader: some View {
        SurfaceHeader(onMenuTap: onMenuTap) {
            // Editable search field styled like the header title
            HStack(spacing: Theme.spacing8) {
                Image(systemName: "magnifyingglass")
                    .font(Theme.Typography.body())
                    .foregroundColor(palette.textMuted)

                TextField(NSLocalizedString("tasks.search_tasks_placeholder", comment: "Search tasks"), text: $searchText)
                    .font(Theme.Typography.headline())
                    .foregroundColor(palette.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isSearchFieldFocused)
                    .accessibilityIdentifier("search.field")

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(palette.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            // Auto-focus the search field when entering search mode
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                isSearchFieldFocused = true
            }
        }
    }

    /// Standard (non-search) floating header
    private var standardHeader: some View {
        SurfaceHeader(onMenuTap: onMenuTap) {
            // Title (with colored priority indicators for My Tasks filters, including ○)
            navigationTitleView
                .font(Theme.Typography.headline())
                .accessibilityIdentifier("taskList.title")
        } actions: {
            // Core's controls in core's order (ADEV-958), each drawn as iOS's own button.
            ForEach(headerControls, id: \.self) { headerControl($0) }
        }
    }

    /// Which controls the list header draws: astrid-core's `surfaceHeader` answer, in its order
    /// (ADEV-997: core's rule is iOS's header). The rotator (list → messages → board) is offered
    /// while it has somewhere to turn to.
    private var headerControls: [SurfaceHeaderPlan.ListControl] {
        guard selectedListId != nil else { return [] }
        return SurfaceHeaderPlan.listHeader(
            isMyTasks: selectedListId == "my-tasks",
            hasList: selectedListId != "my-tasks" && selectedList != nil,
            featured: isViewingFromFeatured,
            isPublic: selectedList?.privacy == .PUBLIC,
            canOpenSettings: canShowListSettings,
            hasBoard: selectedList?.projectId != nil,
            onBoard: taskViewMode == .board,
            messagesPinnedBeside: messagesArePinnedBeside,
            hasMessages: hasMessages)
    }

    @ViewBuilder
    private func headerControl(_ control: SurfaceHeaderPlan.ListControl) -> some View {
        switch control {
        case .copyList:
            Button {
                _Concurrency.Task {
                    await copyList()
                }
            } label: {
                if isCopyingList {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: "doc.on.doc")
                        .font(Theme.Typography.headline())
                        .foregroundColor(Theme.accent)
                }
            }
            .buttonStyle(.plain)
            .disabled(isCopyingList)
        case .viewModeRotator:
            ViewModeRotatorButton(
                mode: $taskViewMode,
                hasBoard: selectedList?.projectId != nil,
                includesMessages: hasMessages && !messagesArePinnedBeside
            )
        case .myTasksFilter:
            // The icon keeps the other icons' colour, as the gear (ADEV-1556); `filteredLine` says what is on.
            Button {
                showingMyTasksFilter = true
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(Theme.Typography.headline())
                    .foregroundColor(palette.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("myTasksFilterButton")
        case .listSettings:
            if selectedList != nil {
                // The gear looks the same in every view: a tint came and went with the view, as the
                // board ignores one filter (ADEV-1165).
                Button {
                    showingListSettings = true
                } label: {
                    Image(systemName: ListViewFilters.settingsSymbol)
                        .font(Theme.Typography.headline())
                        .foregroundColor(palette.textPrimary)
                }
                .buttonStyle(.plain).accessibilityIdentifier("listSettingsButton")
            }
        }
    }

    /// Which filters are on, under the header, where the header offers to change them (ADEV-1708).
    @ViewBuilder
    private var filteredLine: some View {
        if taskViewMode != .messages, headerControls.contains(.myTasksFilter) {
            let place = FilteredLineVisibility.Place.myTasks(myTasksPreferences.preferences)
            if filteredLineVisibility.shows(place),
               let line = FilteredLineRule.myTasks(myTasksPreferences.preferences, lists: listService.lists) {
                FilteredLineBar(line: line, onOpen: { showingMyTasksFilter = true },
                                onHide: { filteredLineVisibility.hide(place, remember: line.hide.remember) }) { myTasksPreferences.clearFilters() }
                    .underSurfaceHeader()
            }
        } else if taskViewMode != .messages, headerControls.contains(.listSettings), let list = selectedList,
                  filteredLineVisibility.shows(.list(list)),
                  let line = FilteredLineRule.list(list, onBoard: taskViewMode == .board, lists: listService.lists,
                                                   projects: ProjectService.shared.projects) {
            FilteredLineBar(line: line, onOpen: { showingListSettings = true },
                            onHide: { filteredLineVisibility.hide(.list(list), remember: line.hide.remember) }) { clearFilters(of: list) }
                .underSurfaceHeader()
        }
    }

    private func clearFilters(of list: TaskList) {
        let onBoard = taskViewMode == .board
        AppActions.perform("Clear filters") {
            let cleared = try await listService.clearFilters(listId: list.id, onBoard: onBoard)
            if let cleared, featuredList?.id == cleared.id { featuredList = cleared }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                // Theme background behind all floating elements
                getPrimaryBackground()
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    // Custom floating header
                    floatingHeader
                    filteredLine

                    // Main content — driven by `taskViewMode`. The rotator
                    // button in the header advances the mode.
                    if taskViewMode == .messages, let listId = selectedListId {
                        ChatPanelView(listId: listId, onSignedIn: {
                            taskViewMode = .list
                        })
                    } else {
                        Group {
                            if (!taskService.hasCompletedInitialLoad || !listService.hasCompletedInitialLoad) || (taskService.isLoading && taskService.tasks.isEmpty) || (isViewingFromFeatured && isLoadingFeaturedTasks) {
                                loadingState
                            } else if taskViewMode == .board,
                                      let projectId = selectedList?.projectId {
                                // Drawn from the projectId: the columns are status lists
                                // on ListService, looked up by it; no Project model needed.
                                ProjectStatusBoardView(
                                    projectId: projectId,
                                    listId: selectedList?.id,
                                    onOpenSidebar: onMenuTap,
                                    onTaskTap: { task in
                                        // A card opens its details as a row does (AITD-679): on
                                        // iPad the panel beside the card — tapping the open card
                                        // closes it — elsewhere the full-screen push (AITD-642).
                                        let outcome = panelTapOutcome(task)
                                        if outcome == .push { TaskPresenter.shared.showTask(task) } else {
                                            selectedTaskForPanel = DetailPanelTap.selection(after: outcome, tapped: task)
                                        }
                                    },
                                    selectedTaskId: selectedTaskForPanel?.id,
                                    onRefresh: pullToRefreshHost.columnsAreRefreshable
                                        ? { await refreshFromPull() } : nil
                                )
                            } else {
                                if let rows = answeredRows, rows.isEmpty {
                                    emptyState
                                } else {
                                    // Unanswered is not empty: an empty list for the moment the
                                    // core takes, never "No tasks" (AITD-460).
                                    taskList(rows: answeredRows ?? [])
                                }
                            }
                        }
                    }

                    // Quick add task at bottom (phone and iPad). Show only
                    // when looking at the list view. Suppressed in board
                    // mode (each column has its own inline footer) and
                    // messages mode (chat has its own input).
                    if taskViewMode == .list {
                        TouchSelectionFooter(scope: touchScope) { composer }
                    }
                }
            }
            .touchSelectionHost(touchScope)
            .ignoresFloatingKeyboard()  // Inside the stack, and in each pushed screen (ADEV-963).
            // Swipe opens the sidebar; the board's carousel owns its pans (ADEV-931, shared).
            .listSidebarSwipe(isBoardMode: taskViewMode == .board, onOpenSidebar: onMenuTap)
            .navigationTitle("")
            .navigationDestination(item: $taskToNavigateTo) { task in
                getTaskDetailView(for: task)
                    .ignoresFloatingKeyboard()
                    .zoomsOutOfRow(zoomSourceTaskId == task.id ? task.id : nil, in: detailZoomNamespace)
                    .onAppear {
                        NotificationCenter.default.post(name: .taskDetailDidAppear, object: nil)
                    }
                    .onDisappear {
                        NotificationCenter.default.post(name: .taskDetailDidDisappear, object: nil)
                    }
            }
            // Popped back to the list (not pushed deeper): flash the row the details closed into.
            .onChange(of: taskToNavigateTo?.id) { closedId, openId in
                if openId == nil, let closedId { flashReturningRow(closedId) }
            }
            .withTaskPresentation()  // Handle global TaskPresenter navigation
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarHidden(true)
            .sheet(isPresented: $showingListSettings) {
                listSettingsSheet.keyboardAwareModal()
            }
            .sheet(isPresented: $showingMyTasksFilter) {
                MyTasksFilterSheet()
            }
            .sheet(isPresented: $showingCopySheet) {
                if let task = taskToCopy {
                    CopyTaskView(task: task, currentListId: nil)
                }
            }
            .sheet(item: $taskToShowInSheet) { task in
                // iPad task detail modal (same view as iPhone navigation)
                NavigationStack {
                    getTaskDetailView(for: task)
                }
                .keyboardAwareModal()
            }
        }
        .task {
            // Only load data once on initial appearance to prevent infinite loop
            guard !hasLoadedInitialData else { return }
            hasLoadedInitialData = true

            // Load data in background to avoid blocking UI on initial load
            // UI will update automatically when data arrives via @Published properties
            _Concurrency.Task {
                do {
                    try await loadData()
                } catch {
                    // Show error to user via taskService
                    taskService.errorMessage = "Failed to load tasks: \(error.localizedDescription)"
                }
            }
        }
        // A list refreshes from the page; a board from each column's own card
        // scroll (AITD-670). A page-level `.refreshable` on the board bounced
        // the column carousel vertically while swiping between columns.
        .modifier(ConditionalRefreshable(
            action: pullToRefreshHost.pageIsRefreshable ? { await refreshFromPull() } : nil
        ))
        // Ask the core for the search box's results; the rows follow when they land (AITD-459).
        // iOS draws each result's subtasks under it, so the core splices them in (AITD-460).
        .task(id: searchSplice) { search.update(query: searchText, splice: searchSplice.splice) }
        // Ask the core for the list's rows; they follow when they land (AITD-460).
        .task(id: rowsQuery) { if let rowsQuery { listRows.update(rowsQuery) } }
        // The first details page of a launch is slow to draw; draw one before it is asked for (ADEV-1218).
        .warmsTaskDetails(with: taskToNavigateTo == nil && selectedTaskForPanel == nil ? filteredTasks.first : nil)
        .onChange(of: isViewingFromFeatured) { _, newValue in
            if newValue, let listId = selectedListId {
                _Concurrency.Task {
                    await loadFeaturedListTasks(listId: listId)
                }
            } else {
                // Clear featured list data when switching to regular lists
                featuredList = nil
                featuredListTasks = []
            }
        }
        // Keep a pane-laying container in step with the rotator (a34d0163).
        .onAppear { onViewModeChange?(taskViewMode) }
        .onChange(of: taskViewMode) { _, newMode in onViewModeChange?(newMode) }
        .onChange(of: selectedListId) { _, newListId in
            // Reset the view-mode rotator: default to board when the new
            // list has one, list otherwise. A fresh selection always
            // resets the default; within a list the user can rotate freely.
            taskViewMode = selectedList?.projectId != nil ? .board : .list
            showMessagesIfAsked(for: ListPresenter.shared.messagesListId)

            if isViewingFromFeatured, let listId = newListId {
                _Concurrency.Task {
                    await loadFeaturedListTasks(listId: listId)
                }
            } else {
                // Clear featured tasks when switching away from featured
                featuredListTasks = []
            }
        }
        // Asked for while this list is already the selected one, or before this view existed.
        .onReceive(ListPresenter.shared.$messagesListId) { showMessagesIfAsked(for: $0) }
        // NOTE: No onChange handler needed for featured lists!
        // User's tasks come from taskService.tasks (source of truth, like regular lists)
        // Other users' tasks come from featuredListTasks (refreshed on load/pull)
        // The merge happens in filteredTasks computed property
    }

    /// A chat mention was opened (ADEV-1704): this list's messages, with no task left over them.
    /// Where messages have a pane beside the list, the container shows that.
    private func showMessagesIfAsked(for listId: String?) {
        guard let listId, listId == selectedListId, !messagesArePinnedBeside else { return }
        taskToNavigateTo = nil
        TaskPresenter.shared.dismiss()
        taskViewMode = .messages
    }

    // MARK: - List Settings Sheet

    @ViewBuilder
    private var listSettingsSheet: some View {
        // Use selectedList which handles both:
        // 1. Featured public lists (from featuredList)
        // 2. User's own lists (from listService.lists)
        if let list = selectedList {
            ListSettingsModal(
                list: list,
                onUpdate: { updatedList in
                    handleListUpdate(original: list, updated: updatedList)
                },
                onDelete: {
                    handleListDelete(listId: list.id)
                },
                onLeave: {
                    handleListLeave(listId: list.id)
                }
            )
        }
    }

    // MARK: - Loading State

    private var loadingState: some View {
        ScrollView {
            // Use same EmptyStateView as splash screen for seamless transition
            EmptyStateView(
                message: NSLocalizedString("tasks.loading", comment: ""),
                buttonTitle: nil,
                buttonAction: nil
            )
            .frame(minHeight: UIScreen.main.bounds.height - 200)
        }
    }

    /// How far this row's card is pushed in by its nesting depth. Capped at four levels —
    /// deeper tasks still render, they just stop stepping further right.
    ///
    /// One definition, used by both the padding that draws it and the drop zone that has to
    /// cover it. Two copies would drift, and the drift would be a dead strip beside the row.
    private func rowIndent(for task: Task) -> CGFloat {
        CGFloat(min(subtaskDepth(task, byId: taskService.tasksById), 4)) * 16
    }

    // MARK: - Re-nesting by drag

    /// Resolve a drop through the SHARED rules and write only what actually changes. Every
    /// zone goes through here, so iOS and the Mac cannot disagree about cycles, about
    /// re-parenting to the parent a task already has, or about writing null over null.
    @discardableResult
    private func applyNesting(zone: DragNestingZone, droppedId: String) -> Bool {
        dropTargetRowId = nil
        guard let dragged = taskService.tasks.first(where: { $0.id == droppedId }) else { return false }
        let outcome = DragNesting.outcome(for: zone, dragged: dragged, byId: taskService.tasksById)
        guard let parentId = DragNesting.parentIdToWrite(for: outcome) else { return false }
        _Concurrency.Task {
            _ = try? await taskService.updateTask(taskId: droppedId, task: dragged,
                                                  parentTaskId: parentId)
        }
        return true
    }

    // MARK: - Task List

    private var touchScope: TouchSelectionScope { TouchSelectionScope(touchSelection, rows: filteredTasks) }

    @ViewBuilder
    private var composer: some View {
        if shouldShowQuickAdd {
            QuickAddTaskView(
                selectedList: selectedList,
                onTaskCreated: { task in
                    // iPad: Show in side panel (replacing any existing), iPhone/forcePush: Push navigation
                    if usesSplitLayout && !forcePushNavigation {
                        withAnimation(.easeInOut(duration: AstridTokens.Motion.mediumDuration)) {
                            selectedTaskForPanel = task
                        }
                    } else {
                        taskToNavigateTo = task
                    }
                }
            )
        }
    }

    private func taskList(rows: [Task]) -> some View {
        // Someone else's public list has nothing to act on, so its rows do not select.
        let touch = isViewingFromFeatured ? nil : touchScope
        return List {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, task in
                TaskRowView(
                    task: task,
                    onToggle: { AppActions.toggleCompleted(task) },
                    isViewingFeaturedPublicList: isViewingFromFeatured,
                    onCopy: {
                        taskToCopy = task
                        showingCopySheet = true
                    },
                    isSelected: touchSelection.ids.contains(task.id) || DetailPanelChrome.rowIsOutlined(
                        taskId: task.id, panelSelectionId: selectedTaskForPanel?.id, returningTaskId: returningTaskId),
                    compactMode: usesSplitLayout,  // Always truncate in the split layout
                    hiddenListIds: rowHiddenListIds,
                    longPressSelects: touch != nil
                )
                // The nesting indent is PADDING INSIDE the row, not a row inset (task 4eb92ce1).
                // It looks identical — the card still starts at the indent — but the row view
                // now spans the full width, so the drop target below covers the empty gutter
                // the indent creates. As a `listRowInsets` leading value it did not, and that
                // gutter is exactly where you drag a subtask to pull it out of its parent.
                .padding(.leading, rowIndent(for: task))
                .taskListRowChrome(isFirst: index == 0, background: getPrimaryBackground())  // ADEV-900
                .touchSelectable(task.id, in: touch) { openRow(task) }
                .matchedTransitionSource(id: task.id, in: detailZoomNamespace)
                // Re-nesting by drag. Extracted into one modifier because inlining it here
                // pushed the row body past what the type-checker will solve.
                .modifier(TaskRowNestingDrop(task: task,
                                             indent: rowIndent(for: task),
                                             reorders: isManualSortEnabled,
                                             targetedRowId: $dropTargetRowId,
                                             insertionLineAboveId: $insertionLineAboveId,
                                             outdentBandRowId: $outdentBandRowId,
                                             draggingTaskId: $draggingTaskId,
                                             onDrop: applyNesting))
            }
            .onMove(perform: reorder)  // no swipe acts on a row (ADEV-1262, core D80)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(getPrimaryBackground())
        // Selected-row highlight is instant even though the container animates the
        // detail panel's slide.
        .animation(nil, value: selectedTaskForPanel?.id)
    }

    private func openRow(_ task: Task) {
        // iPad: toggle the side panel (tap the same task to close). Set instantly so the row's
        // selected state changes immediately; the panel's slide is animated by the container.
        // iPhone / forced-push: push to navigation.
        let outcome = panelTapOutcome(task)
        if outcome != .push {
            selectedTaskForPanel = DetailPanelTap.selection(after: outcome, tapped: task)
        } else {
            zoomSourceTaskId = DetailPanelChrome.zoomsFromRow(
                usesSplitLayout: usesSplitLayout, forcePushNavigation: forcePushNavigation
            ) ? task.id : nil
            taskToNavigateTo = task
        }
    }

    private func panelTapOutcome(_ task: Task) -> DetailPanelTap.Outcome {  // rows and cards alike (ADEV-861)
        DetailPanelTap.outcome(current: selectedTaskForPanel?.id, tapped: task.id, splitLayout: usesSplitLayout, forcePush: forcePushNavigation)
    }

    /// Rows to render, in order, subtasks spliced under their parents — astrid-core's answer
    /// (AITD-460): `rowsForList` for a list, My Tasks or everything, `searchTasks` while
    /// searching (AITD-459). Both are asked asynchronously (see `rowsQuery`); this only looks the
    /// answered ids up in the service's tasks, and only when they or the tasks change. `nil`
    /// until the core has answered for this list at least once.
    private var answeredRows: [Task]? {
        let ids: [String]?
        if selectedListId == "search" && searchText.isEmpty {
            ids = []   // search mode with no query: nothing yet
        } else if !searchText.isEmpty {
            ids = search.resultIds
        } else {
            ids = rowsQuery.flatMap { listRows.ids(for: $0.listId) }
        }
        let key = TaskListRowsKey(tasks: taskService.tasks, featuredListTasks: featuredListTasks, ids: ids)
        return rowsMemo.value(for: key) {   // AITD-455
            guard let ids else { return nil }
            if !searchText.isEmpty { return search.results(in: taskService.tasksById) }
            return listRows.rows(ids, in: taskService.tasksById)
        }
    }

    private var filteredTasks: [Task] { answeredRows ?? [] }

    /// The search box's question: the text, and how iOS splices subtasks under the results.
    private struct SearchQuestion: Equatable {
        let text: String
        let splice: TaskSearchModel.Splice
    }

    private var searchSplice: SearchQuestion {
        SearchQuestion(text: searchText,
                       splice: .init(subtaskDisplay: UserSettingsService.shared.settings.subtaskDisplay,
                                     listShowSubtasks: selectedList?.showSubtasks))
    }

    /// What the core is asked for the rows on screen (AITD-460) — every input of iOS's list as
    /// this view holds it, so the answer is for what is showing rather than what the cache last
    /// heard. `nil` while searching: those rows are `search`'s.
    private var rowsQuery: ListRowsModel.Query? {
        if !searchText.isEmpty || selectedListId == "search" { return nil }
        let display = UserSettingsService.shared.settings.subtaskDisplay ?? "indented"   // nil splices, as it always did
        let userId = AuthManager.shared.userId

        // A featured public list: your own tasks in it plus other people's public ones, which the
        // cache does not hold, so they travel with the question.
        if isViewingFromFeatured {
            guard let listId = selectedListId else { return nil }
            let merged = TaskListRows.mergeFeatured(tasks: taskService.tasks, featuredListTasks: featuredListTasks,
                                                    listId: listId, currentUserId: userId)
            var shown = selectedList ?? TaskList(id: listId, name: "")
            if selectedList == nil { shown.filterCompletion = "all" }   // nothing to filter by
            return .init(listId: listId, list: shown, tasks: merged, subtaskDisplay: display,
                         currentUserId: userId)
        }
        // My Tasks: what is assigned to me (CONTRACTS D25), by the filters synced across devices.
        if selectedListId == "my-tasks" {
            return .init(listId: ListRowsModel.myTasksId, myTasks: myTasksPreferences.preferences,
                         subtaskDisplay: display, currentUserId: userId)
        }
        if let selectedList {
            return .init(listId: selectedList.id, list: selectedList, subtaskDisplay: display,
                         currentUserId: userId)
        }
        // No list: every task, the default completion window, highest priority first.
        return .init(listId: ListRowsModel.everythingId, list: ListRowsModel.everything,
                     subtaskDisplay: display, currentUserId: userId)
    }

    /// Check if manual sorting is enabled for the current list
    /// List ids to hide as chips on each task row — namely the list
    /// the user is currently viewing. Virtual lists (`my-tasks`,
    /// `search`, featured) don't have a meaningful id to hide.
    private var rowHiddenListIds: Set<String> {
        guard let listId = selectedListId,
              !["my-tasks", "search", "shared", "favorites"].contains(listId),
              !isViewingFromFeatured else {
            return []
        }
        return [listId]
    }

    private var isManualSortEnabled: Bool {
        // Handle My Tasks separately
        if selectedListId == "my-tasks" {
            return myTasksPreferences.preferences.sortBy == "manual"
        }

        // For regular lists: must exist, not be virtual, and have manual sort enabled
        guard let list = selectedList,
              list.isVirtual != true else {
            return false
        }

        // Check if list's sortBy is set to "manual"
        return list.sortBy == "manual"
    }

    /// Reorder only where the order is the person's own. Anywhere else the list still took every
    /// drop as a move, did nothing with it, and the row under it never nested (ADEV-1342).
    private var reorder: ((IndexSet, Int) -> Void)? {
        guard isManualSortEnabled else { return nil }
        return { moveTask(from: $0, to: $1) }
    }

    /// Handle task reordering via drag & drop
    private func moveTask(from source: IndexSet, to destination: Int) {
        // Only allow reordering when manual sort is enabled
        guard isManualSortEnabled,
              let listId = selectedListId else {
            return
        }

        // Get ALL tasks in this list (not just filtered - need to include completed tasks, etc.)
        let allTasksInList = taskService.tasks.filter { task in
            task.lists?.contains(where: { $0.id == listId }) ?? false ||
            task.listIds?.contains(listId) ?? false
        }

        // Get currently displayed (filtered) tasks
        var displayedTasks = filteredTasks
        displayedTasks.move(fromOffsets: source, toOffset: destination)

        // Start with the new order from displayed tasks
        var completeOrder = displayedTasks.map { $0.id }

        // Append tasks that exist in the list but aren't currently displayed
        // Order them by creation date descending (newest first)
        let displayedTaskIds = Set(completeOrder)
        let hiddenTasks = allTasksInList.filter { !displayedTaskIds.contains($0.id) }
        let hiddenTasksSorted = hiddenTasks.sorted { task1, task2 in
            let date1 = task1.createdAt ?? Date.distantPast
            let date2 = task2.createdAt ?? Date.distantPast
            return date1 > date2  // Descending (newest first)
        }
        completeOrder.append(contentsOf: hiddenTasksSorted.map { $0.id })


        // Update order via API (no optimistic update - SwiftUI handles visual reordering)
        _Concurrency.Task {
            do {
                if listId == "my-tasks" {
                    // Update My Tasks manual order in preferences
                    var updatedPrefs = myTasksPreferences.preferences
                    updatedPrefs.manualSortOrder = completeOrder
                    await myTasksPreferences.updatePreferences(updatedPrefs)
                } else {
                    // Update list's manual order
                    try await listService.updateManualOrder(listId: listId, order: completeOrder)
                }
            } catch {
            }
        }
    }

    // MARK: - Empty State

    /// Empty, still loading, or could not load (ADEV-1326). A featured list has a load of its own,
    /// and a search nobody has typed yet has none.
    private var emptyState: some View {
        let ownLoad: FirstLoad? = isViewingFromFeatured ? (featuredLoadFailed ? .failed : .done)
            : selectedListId == "search" && searchText.isEmpty ? .done : nil
        return TaskListEmptyState(message: getEmptyStateMessage(), load: ownLoad, onRefresh: refreshFromPull)
    }

    /// Get contextual empty state message based on list type
    private func getEmptyStateMessage() -> String {
        EmptyListCopy.taskList(selectedListId: selectedListId, searchText: searchText, list: selectedList,
                               canAdd: shouldShowQuickAdd, featured: isViewingFromFeatured,
                               filtered: listRows.filtersHideEverything(in: rowsQuery?.listId))
    }

    // MARK: - Actions

    /// Copy the featured list being viewed into the user's own lists.
    ///
    /// This used to be a stub whose TODO outlived the endpoint it was waiting for: the button was
    /// user-reachable, showed a spinner for one frame, and copied nothing (AITD-348). The Mac has
    /// been doing it correctly all along — see `MacSettingsPanels.copy(_:)`.
    private func copyList() async {
        guard case .copy(let listId) = FeaturedListCopyPlan.decide(
            selectedListId: selectedList?.id, isCopying: isCopyingList
        ) else { return }

        isCopyingList = true
        defer { isCopyingList = false }

        do {
            _ = try await RemoteResourceService.shared.copyList(listId: listId)
            // Refresh so the copy actually appears in the user's lists — without this the request
            // succeeds invisibly, which reads to the user exactly like the old no-op.
            _ = try? await listService.fetchLists()
        } catch {
            taskService.errorMessage = Brand.localized("lists.copy_failed")
        }
    }

    private func loadFeaturedListTasks(listId: String) async {
        isLoadingFeaturedTasks = true
        defer { isLoadingFeaturedTasks = false }

        do {
            let tasks = try await taskService.fetchFeaturedListTasks(listId, list: selectedList)

            // Merge optimistic tasks from taskService that belong to this list
            // This ensures newly added tasks don't disappear during the reload
            let optimisticTasks = taskService.tasks.filter {
                $0.id.hasPrefix("temp_") && $0.listIds?.contains(listId) == true
            }

            var mergedTasks = tasks
            for optTask in optimisticTasks {
                if !mergedTasks.contains(where: { $0.id == optTask.id }) {
                    mergedTasks.insert(optTask, at: 0)
                }
            }

            featuredListTasks = mergedTasks
            featuredLoadFailed = false
        } catch {
            featuredListTasks = []
            featuredLoadFailed = true
        }
    }

    /// Where the pull lives right now: the page, or each board column (AITD-670).
    private var pullToRefreshHost: PullToRefreshHost {
        .resolve(showingBoard: taskViewMode == .board && selectedList?.projectId != nil)
    }

    /// What a pull runs, whether on the list's page or a board column (AITD-670): one
    /// action, so the two cannot drift.
    private func refreshFromPull() async {
        do {
            try await loadData()
        } catch {
            // Errors on refresh are less critical, don't show to user
        }
        PullToRefresh.nudgeSyncProviders()
        filteredLineVisibility.peek()
    }

    private func loadData() async throws {

        // On My Tasks view, include user tasks to catch tasks not in lists
        // Otherwise, only fetch tasks from lists (faster, lighter)
        let shouldIncludeUserTasks = selectedListId == "my-tasks"

        if shouldIncludeUserTasks {
        }

        // Always do full sync on manual refresh to ensure all tasks are visible
        // This is what users expect from pull-to-refresh behavior
        try await syncManager.performFullSync(includeUserTasks: shouldIncludeUserTasks)

        // If viewing a featured public list, refresh after sync completes
        // This ensures we get the latest server data INCLUDING any newly created tasks
        if isViewingFromFeatured, let listId = selectedListId {
            await loadFeaturedListTasks(listId: listId)
        }
    }

    // MARK: - Helper Methods

    /// The row the zoomed details just closed into wears the selection outline for one beat.
    private func flashReturningRow(_ taskId: String) {
        guard zoomSourceTaskId == taskId else { return }
        zoomSourceTaskId = nil
        returningTaskId = taskId
        DispatchQueue.main.asyncAfter(deadline: .now() + DetailPanelChrome.returnFlashDuration) {
            guard returningTaskId == taskId else { return }
            withAnimation(DetailPanelChrome.panelAnimation) { returningTaskId = nil }
        }
    }

    @ViewBuilder
    private func getTaskDetailView(for task: Task) -> some View {
        let isReadOnly = shouldShowTaskAsReadOnly(task: task)
        if isReadOnly {
            TaskDetailViewOnly(task: task)
        } else {
            TaskDetailViewNew(task: task, isReadOnly: false)
        }
    }

    /// Determine if a task should be shown as read-only. The rule is shared with the iPad panel
    /// (`iPadTaskManagerView`): `ListPermissions.isTaskDetailReadOnly` (ADEV-1034, CLAUDE.md rule 8).
    private func shouldShowTaskAsReadOnly(task: Task) -> Bool {
        ListPermissions.isTaskDetailReadOnly(task, viewing: selectedList, knownLists: listService.lists,
                                             isViewingFromFeatured: isViewingFromFeatured,
                                             isMyTasks: selectedListId == "my-tasks",
                                             userId: AuthManager.shared.userId)
    }

    private func handleListUpdate(original: TaskList, updated: TaskList) {
        // The diff itself is `ListSettingsPayload` (AITD-409) — pure, and tested there. It used
        // to be ~85 lines of near-identical comparisons inlined here, which is how the
        // "Recently completed" field came to be missing from the request for a while.
        let updates = ListSettingsPayload.updates(original: original, updated: updated)
        guard !updates.isEmpty else { return }

        _Concurrency.Task {
            do {
                _ = try await listService.updateListAdvanced(listId: updated.id, updates: updates)
                // Not calling fetchLists() — updateListAdvanced already applied the server response.
            } catch {
                // Local 404 only: updateListAdvanced swallows a server refusal and returns
                // the optimistic list rather than throwing, so reporting here would announce
                // a programming error and still miss the real one. That one is AITD-410.
            }
        }
    }

    private func handleListDelete(listId: String) {
        _Concurrency.Task {
            do {
                try await listService.deleteList(listId: listId)
            } catch {
                // Straight to the API, no Outbox row to retry it: a refused delete used to
                // vanish, then the list reappeared at the next fetch unexplained (AITD-406).
                AppErrorCenter.shared.report("Delete list", error)
            }
            selectedListId = "my-tasks"  // Redirect to My Tasks instead of All Tasks
        }
        showingListSettings = false
    }

    private func handleListLeave(listId: String) {
        showingListSettings = false
        selectedListId = "my-tasks"
        _Concurrency.Task {
            _ = try? await listService.fetchLists()
        }
    }

    // MARK: - Theme Helpers

    /// Get primary background color based on current theme
    private func getPrimaryBackground() -> Color {
        if effectiveTheme == "ocean" {
            return Theme.Ocean.bgPrimary  // Cyan for Ocean
        }
        return effectiveTheme == "dark" ? Theme.Dark.bgPrimary : Theme.bgPrimary
    }

}

#Preview {
    TaskListView()
}

/// Re-nesting a task by dragging it, on iOS — the Mac's pattern, ported (task 4eb92ce1).
///
/// **Three separate drop targets, not one target with three zones.** iOS used to attach a
/// single `dropDestination` to the row and work out which of the three outcomes you meant
/// from the drop COORDINATES. Two things were wrong with that:
///
///  · **You could not see what would happen.** All three zones lit the same border, so
///    nesting, promoting and outdenting were indistinguishable until after you let go.
///  · **`.dropDestination` inside a `List` does not reliably receive the event at all.** The
///    row's own handling swallows the higher-level modifier — the same defect that left the
///    Mac's checkbox dead (652edb22) and its drag unable to start (83f45d49). Nor does `.onDrop`,
///    which works on the Mac: on iOS the list takes the drag first (ADEV-1342, `RowDropTarget`).
///
/// So each outcome is now its own view with its own target and its own highlight, exactly
/// as `MacRootView` does it: the row body nests, the line above promotes to top level, the
/// leading band outdents one level.
///
/// **The overlays exist only while a drag is in flight.** That was the original objection to
/// having any — an overlay per row sitting on top waiting to swallow taps, which this list
/// has been bitten by before. Gating them on `draggingTaskId` answers it: at rest there is
/// nothing over the row, and the targets appear only once there is a drag to catch.
struct TaskRowNestingDrop: ViewModifier {
    let task: Task
    /// The row's nesting indent, so the band covers the gutter it creates (4eb92ce1).
    let indent: CGFloat
    /// The drag reorders the list: the targets stay down, because the list hears of a drag only
    /// where no row takes it.
    let reorders: Bool
    @Binding var targetedRowId: String?
    @Binding var insertionLineAboveId: String?
    @Binding var outdentBandRowId: String?
    @Binding var draggingTaskId: String?
    let onDrop: (DragNestingZone, String) -> Bool

    func body(content: Content) -> some View {
        content
            // `.onDrag`, not `.draggable`: same reason the Mac switched. `.draggable` claims
            // the first touch as a possible drag and swallows the tap that opens the task.
            .onDrag {
                if !reorders { draggingTaskId = task.id }
                return NSItemProvider(object: task.id as NSString)
            }
            .overlay { if draggingTaskId != nil { target($targetedRowId, zone: .onRow(task.id)) } }
            .overlay {
                if targetedRowId == task.id {
                    RoundedRectangle(cornerRadius: Theme.radiusMedium)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) { if draggingTaskId != nil { insertionLine } }
            .overlay(alignment: .leading) { if draggingTaskId != nil { outdentBand } }
    }

    /// "Top level, here." Drawn flush left, at top-level indent, so the affordance shows where
    /// the task will land rather than only saying so.
    private var insertionLine: some View {
        Rectangle()
            .fill(insertionLineAboveId == task.id ? Theme.accent : Color.clear)
            .frame(height: 2)
            // A 2pt line is not something anyone can hit with a finger; the padded band is
            // the target, and it is more generous here than on the Mac for that reason.
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .overlay { target($insertionLineAboveId, zone: .betweenRows(above: task.id)) }
            // The line is the only thing describing this affordance, so it carries the words.
            .accessibilityLabel(NSLocalizedString("subtasks.promote_drop_target", comment: ""))
            .accessibilityIdentifier(SubtaskPromotion.dropTargetId)
    }

    /// "Out one level." Wide enough to cover this row's indent gutter — the empty space the
    /// indent creates is exactly where a person drags a subtask to pull it out.
    private var outdentBand: some View {
        GeometryReader { geo in
            let lit = outdentBandRowId == task.id
            RoundedRectangle(cornerRadius: 4)
                .fill(lit ? Theme.accent.opacity(0.18) : Color.clear)
                .overlay(alignment: .leading) {
                    Image(systemName: "arrow.left.to.line")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(lit ? Theme.accent : Color.clear)
                        .padding(.leading, 6)
                }
                .frame(width: DragNesting.outdentBandWidth(rowWidth: geo.size.width, indent: indent))
                .contentShape(Rectangle())
                .overlay { target($outdentBandRowId, zone: .outdent) }
                .accessibilityLabel(NSLocalizedString("subtasks.outdent_drop_target", comment: ""))
        }
    }

    /// One outcome's target. Every one resolves its drop through the shared rules, so the three
    /// cannot disagree about cycles.
    private func target(_ lit: Binding<String?>, zone: DragNestingZone) -> RowDropTarget {
        RowDropTarget(isTargeted: hover(lit), onDragEnded: { draggingTaskId = nil },
                      onDrop: { droppedId in _ = onDrop(zone, droppedId) })
    }

    /// Hover binding for one target, matching the Mac's inline shape.
    ///
    /// Clearing is conditional on purpose: as the finger moves from the band to the row body,
    /// the row lights before the band reports that it left, and an unconditional `nil` on
    /// leaving would then blank the highlight that had just been set correctly.
    private func hover(_ lit: Binding<String?>) -> Binding<Bool> {
        Binding(
            get: { lit.wrappedValue == task.id },
            set: { hovering in
                lit.wrappedValue = hovering ? task.id
                    : (lit.wrappedValue == task.id ? nil : lit.wrappedValue)
            }
        )
    }
}
