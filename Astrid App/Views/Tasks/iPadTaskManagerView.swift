import SwiftUI

/// Wrapper view that adapts TaskListView for iPad side panel presentation
/// Instead of opening tasks in a sheet, it sets the selectedTask binding
/// which the parent iPadTaskManagerView uses to show the detail panel
private struct iPadTaskListView: View {
    @Binding var selectedListId: String?
    @Binding var isViewingFromFeatured: Bool
    @Binding var featuredList: TaskList?
    @Binding var searchText: String
    @Binding var selectedTask: Task?
    var onMenuTap: (() -> Void)?
    var onViewModeChange: ((HeaderToggleSegment) -> Void)?

    var body: some View {
        if let projectId = ProjectViewRule.projectId(fromSelection: selectedListId) {
            // A project opened from the sidebar (ADEV-711).
            // Its rows and cards open the same side panel a list's do (ADEV-861).
            ProjectTasksView(projectId: projectId, onMenuTap: onMenuTap,
                             selectedTaskForPanel: $selectedTask,
                             onViewModeChange: onViewModeChange)
        } else {
            taskList
        }
    }

    private var taskList: some View {
        TaskListView(
            selectedListId: $selectedListId,
            isViewingFromFeatured: $isViewingFromFeatured,
            featuredList: $featuredList,
            searchText: $searchText,
            selectedTaskForPanel: $selectedTask,
            onMenuTap: onMenuTap,
            onViewModeChange: onViewModeChange,
            // List messages get their own pane out here, so the rotator must not
            // offer them as a view that replaces the list (a34d0163).
            messagesArePinnedBeside: true
        )
    }
}

/// How the content sits while the picker drawer is behind it: slid aside, dimmed, and inert once
/// the drawer is most of the way open.
///
/// A modifier rather than an `if` around the content, because the layout that offers the drawer
/// and the one that does not must be the SAME view — a 3-column board toggling full screen would
/// otherwise be rebuilt, and `TaskListView.taskViewMode` is `@State`, so it would snap back to
/// list view and drop straight out of full screen. `isAvailable: false` just zeroes the effects.
private struct SlidingPickerChrome: ViewModifier {
    let isAvailable: Bool
    let isOpen: Bool
    let drawerWidth: CGFloat
    let dragOffset: CGFloat
    let progress: CGFloat

    func body(content: Content) -> some View {
        let progress = isAvailable ? progress : 0
        let offset = isAvailable ? (isOpen ? drawerWidth + dragOffset : dragOffset) : 0
        content
            .offset(x: offset)
            .sidebarDrawerContentLook(progress: progress)
    }
}

/// iPad-specific task manager view with adaptive column layout
/// Landscape: sidebar | task list | task details (always 3-column, details ~50% width)
/// Portrait: task list | task details (sidebar hidden, accessible via hamburger menu)
struct iPadTaskManagerView: View {
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @AppStorage("iPadLandscapeColumns") private var landscapeColumns: Int = 3
    @AppStorage("iPadPortraitMode") private var portraitMode: String = "twoColumn"
    @EnvironmentObject var authManager: AuthManager

    @Binding var selectedListId: String?
    @Binding var isViewingFromFeatured: Bool
    @Binding var featuredList: TaskList?
    /// The lists this device knows, with full rosters: what the detail panel's read-only answer
    /// is asked of (ADEV-1034).
    @ObservedObject private var listService = ListService.shared

    // Search state (managed at this level, passed to sidebar and task list)
    @State private var searchText = ""
    @State private var shouldScrollSidebarToTop = false

    // Selected task for detail panel
    @State private var selectedTask: Task?
    /// Where a decision matrix sits in the detail panel, so its sideways scroll keeps the panel open (AITD-594).
    @State private var sidewaysScrollRegions: [CGRect] = []
    /// What the list column is currently drawing, reported by TaskListView's rotator. The pane
    /// layout turns on it: messages ride beside a LIST, and stand down for a board (a34d0163).
    @State private var listViewMode: HeaderToggleSegment = .list
    @AppStorage("iPadBoardFullScreen") private var boardFullScreen: Bool = false
    /// The messages pane's hide/show, remembered on this iPad apart from the picker's (AITD-485).
    @AppStorage("iPadMessagesPaneHidden") private var messagesPaneHidden: Bool = false
    /// The 3-column picker pane, hidden with the hamburger (ADEV-879). Remembered on this iPad.
    @AppStorage("iPadSidebarHidden") private var sidebarHidden: Bool = false
    // Expanded task detail (task c5ba07ed). Stored so TaskListView's board can open a task
    // straight to full screen (AITD-636), but it lasts one task: closing the panel resets it,
    // and the app starts with it off (AITD-648).
    @AppStorage("iPadDetailFullScreen") private var detailFullScreen: Bool = false

    // Portrait mode: sidebar shown via sliding overlay (like iPhone)
    @State private var showingSidebar = false
    @State private var dragOffset: CGFloat = 0
    @State private var hasScrolledDuringDrag = false
    /// The shell's height with the keyboard ignored, so the keyboard never decides the
    /// orientation (ADEV-963). 0 until measured.
    @State private var keyboardFreeHeight: CGFloat = 0

    /// One canonical curve for the detail panel, so every open and close path (tap-again, swipe,
    /// close button, list switch) feels identical: `motion.panel`, as on the Mac and web (AITD-607).
    private static var panelAnimation: Animation { DetailPanelChrome.panelAnimation }

    /// The panel fades in where it belongs, arrow and all, and fades out there (ADEV-862: it used
    /// to slide in from beside the row, AITD-607). `panelOpenSlide` owns the distance.
    private func panelTransition(side: BoardCardCallout.Side) -> AnyTransition {
        .offset(x: (side == .trailing ? -1 : 1) * DetailPanelChrome.panelOpenSlide(side: side))
            .combined(with: .opacity)
    }

    /// The content area's frame in the global space: the viewport the panel docks inside.
    @State private var contentFrame: CGRect = .zero

    /// The open panel's card in the global space: what "outside" means for a tap (ADEV-860).
    @State private var detailPanelFrame: CGRect?

    /// Where a board card's panel goes: beside the card, on whichever side has more room, its
    /// arrow's tip touching the card — astrid-core's callout rule (AITD-679). nil for a list's
    /// panel, which stays docked trailing beside the list, and for full screen.
    private func boardPlacement(for task: Task, detailWidth: CGFloat) -> BoardCardCallout.Placement? {
        guard listViewMode == .board, !detailFullScreen,
              let opened = selectedRowReporter.openedCard, opened.taskId == task.id,
              contentFrame.width > 0 else { return nil }
        return BoardCardCallout.placement(card: opened.frame, viewport: contentFrame, panelWidth: detailWidth)
    }

    /// The panel: beside the card it came from on a board, docked trailing beside a list.
    @ViewBuilder
    private func placedDetailPanel(width: CGFloat, detailWidth: CGFloat, columns: Int) -> some View {
        if let task = selectedTask {
            if let placed = boardPlacement(for: task, detailWidth: detailWidth) {
                taskDetailPanel(for: task, side: placed.side, besideCard: true, columns: columns)
                    .frame(width: placed.frame.width, height: placed.frame.height)
                    .offset(x: placed.frame.minX - contentFrame.minX, y: placed.frame.minY - contentFrame.minY)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(panelTransition(side: placed.side))
            } else {
                taskDetailPanel(for: task, side: .trailing, besideCard: false, columns: columns)
                    .frame(width: detailWidth)
                    .transition(panelTransition(side: .trailing))
            }
        }
    }

    /// Where the selected row is, so the panel's arrow can point at it (AITD-607).
    @StateObject private var selectedRowReporter = SelectedRowReporter()

    /// One canonical curve for the picker drawer, shared by every open and close path.
    private static var drawerAnimation: Animation? { ReducedMotion.drawerSpring() }

    /// How far the picker drawer is open, 0…1, for a drawer `drawerWidth` wide. Its width is
    /// `iPadPaneLayout.pickerWidth`: 3-column's drawer is the pane's width (ADEV-880).
    private func sidebarProgress(drawerWidth: CGFloat) -> CGFloat {
        let targetOffset = max(1, drawerWidth)
        if showingSidebar {
            let currentOffset = targetOffset + dragOffset
            return max(0, min(1, currentOffset / targetOffset))
        } else {
            return max(0, min(1, dragOffset / targetOffset))
        }
    }

    // Effective theme - Auto resolves to Light or Dark based on time of day
    private var effectiveTheme: ThemeMode {
        themeMode.resolved(for: colorScheme)
    }

    // Theme-aware background
    @ViewBuilder
    private var themeBackground: some View {
        switch effectiveTheme {
        case .ocean:
            Theme.Ocean.bgPrimary  // Cyan for Ocean
        case .dark:
            Theme.Dark.bgPrimary  // Dark gray for Dark theme
        case .light:
            Theme.bgPrimary  // White for Light theme
        case .auto:
            // Should never reach here since effectiveTheme resolves auto
            Theme.bgPrimary
        }
    }

    var body: some View {
        GeometryReader { geometry in
            // Use geometry to detect landscape (width > height) since iPad has .regular size class in both orientations
            // ...judged with the keyboard ignored: a portrait iPad under the keyboard is wider than
            // tall, and swapping layouts mid-typing rebuilt every pane and dropped the field (ADEV-963).
            let isLandscapeOrientation = iPadPaneLayout.isLandscape(
                width: geometry.size.width, height: geometry.size.height,
                heightIgnoringKeyboard: keyboardFreeHeight)
            // Clamped once, here: mid keyboard or resize the reader can report a zero, negative
            // or non-finite width, and every `.frame(width:)` below is derived from it (ADEV-447).
            let width = iPadPaneLayout.frameDimension(geometry.size.width)

            if isLandscapeOrientation {
                if landscapeColumns == 2 {
                    // Landscape 2-column: sliding sidebar (like portrait)
                    threeColumnPortraitLayout(width: width, isLandscape: true)
                } else {
                    // Landscape 3-column: sidebar permanently visible | tasks | details
                    threeColumnLandscapeLayout(width: width)
                }
            } else {
                if portraitMode == "iPhone" {
                    // Portrait single-column is now handled by MainTabView using iPhoneLayout.
                    // This branch is a fallback — use portrait 2-column layout.
                    threeColumnPortraitLayout(width: width, isLandscape: false)
                } else {
                    // Portrait 2-column: sliding sidebar
                    threeColumnPortraitLayout(width: width, isLandscape: false)
                }
            }
        }
        .background {
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { keyboardFreeHeight = $0 }
        }
        .environment(\.selectedRowReporter, selectedRowReporter)
        // A tap on the list, the board or the messages beside the open task closes it, as a
        // click does on the Mac's pop-out (ADEV-860, ADEV-829).
        .detailPanelClosesOnOutsideTap(
            isActive: DetailPanelOutsideTap.isActive(hasOpenTask: selectedTask != nil,
                                                     isFullScreen: detailFullScreen),
            panel: detailPanelFrame,
            selection: $selectedTask
        )
        .withReminderPresentation()
        // Route presenter-driven task opens (subtask rows, parent-task links,
        // deep links) into the side detail panel instead of the list column's
        // navigation stack.
        .onAppear {
            if selectedTask == nil { detailFullScreen = DetailPanelChrome.fullScreenAtLaunch }
            TaskPresenter.shared.panelHandler = { task in
                selectedTask = task
            }
        }
        // Full screen lasts one task: closing the panel puts the next one back in the side
        // panel (AITD-648).
        .onChange(of: selectedTask?.id) { _, newId in
            detailFullScreen = DetailPanelChrome.fullScreen(detailFullScreen,
                                                            afterSelectionChangeTo: newId)
            if newId == nil {
                selectedRowReporter.forgetOpenedCard()
                detailPanelFrame = nil
            }
        }
        .onDisappear {
            TaskPresenter.shared.panelHandler = nil
        }
        // Close task details when list changes. Bare assignment — the container's
        // panelAnimation drives the slide-out (a nested withAnimation here fought it).
        .onChange(of: selectedListId) { _, _ in
            selectedTask = nil
        }
    }

    // MARK: - 3-Column Landscape Layout (Sidebar permanently visible)

    @ViewBuilder
    private func threeColumnLandscapeLayout(width: CGFloat) -> some View {
        let showsMessages = showsMessagesPane(columns: 3)
        let panes = iPadPaneLayout.widths(total: width, columns: 3,
                                          showsMessages: showsMessages,
                                          boardFullScreen: isBoardFullScreen,
                                          messagesHidden: messagesPaneHidden,
                                          besideBoard: listViewMode == .board,
                                          sidebarHidden: sidebarHidden)
        let detailWidth = iPadPaneLayout.detailWidth(total: width, columns: 3,
                                                     showsMessages: showsMessages,
                                                     isFullScreen: detailFullScreen,
                                                     messagesHidden: messagesPaneHidden,
                                                     besideBoard: listViewMode == .board,
                                                     sidebarHidden: sidebarHidden)
        // A full-screen board takes the picker's pane away, so the hamburger opens the picker
        // as a sliding drawer instead — exactly what it does in 2-column (AITD-388).
        let showsDrawer = iPadPaneLayout.showsSlidingPicker(columns: 3,
                                                            boardFullScreen: isBoardFullScreen)
        let drawerWidth = iPadPaneLayout.pickerWidth(total: width, columns: 3)

        ZStack(alignment: .leading) {
            // Full-screen background (fills safe areas — fixes black in dark mode)
            themeBackground
                .ignoresSafeArea()

            // The drawer waits underneath; the board slides off it when it opens.
            if showsDrawer {
                pickerDrawer(width: drawerWidth)
            }

            HStack(spacing: 0) {
                // Left: list picker — permanently visible, except under a full-screen board.
                if panes.sidebar > 0 {
                    NavigationStack {
                        ListSidebarView(
                            selectedListId: $selectedListId,
                            isViewingFromFeatured: $isViewingFromFeatured,
                            featuredList: $featuredList,
                            searchText: $searchText,
                            shouldScrollToTop: $shouldScrollSidebarToTop
                        )
                        .environmentObject(authManager)
                        .ignoresFloatingKeyboard()
                    }
                    .frame(width: panes.sidebar)
                    .background(themeBackground)

                    Divider()
                }

                // Centre: task list (or board). Right: list messages. The task detail is a
                // trailing OVERLAY sized to the messages pane, so opening a task covers the
                // messages and never the list you are working in (a34d0163).
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        Group {
                            if selectedListId == "settings" {
                                NavigationStack {
                                    SettingsView()
                                        .environmentObject(authManager)
                                        .ignoresFloatingKeyboard()
                                }
                            } else if selectedListId == "profile", let userId = authManager.userId {
                                NavigationStack {
                                    UserProfileView(userId: userId, isRootDestination: true)
                                        .environmentObject(authManager)
                                        .ignoresFloatingKeyboard()
                                }
                            } else {
                                // The hamburger hides and shows the picker's pane, or opens the
                                // drawer where the picker has no pane (ADEV-879).
                                iPadTaskListView(
                                    selectedListId: $selectedListId,
                                    isViewingFromFeatured: $isViewingFromFeatured,
                                    featuredList: $featuredList,
                                    searchText: $searchText,
                                    selectedTask: $selectedTask,
                                    onMenuTap: { menuTap(columns: 3) },
                                    onViewModeChange: { listViewMode = $0 }
                                )
                            }
                        }
                        .frame(width: panes.list)

                        if showsMessages, let listId = selectedListId {
                            messagesPane(listId: listId, width: panes.messages)
                        }
                    }
                    .frame(width: panes.list + panes.messages)

                    placedDetailPanel(width: panes.list + panes.messages, detailWidth: detailWidth, columns: 3)
                }
                .frame(width: panes.list + panes.messages)
                .environment(\.splitSidebarReveal, revealSwipeAction(columns: 3, isLandscape: true))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { contentFrame = $0 }
                // Slide the detail overlay + board scroll room in/out on selection.
                .animation(Self.panelAnimation, value: selectedTask?.id)
            }
            .modifier(SlidingPickerChrome(isAvailable: showsDrawer, isOpen: showingSidebar,
                                          drawerWidth: drawerWidth, dragOffset: dragOffset,
                                          progress: sidebarProgress(drawerWidth: drawerWidth)))

            if showsDrawer && showingSidebar {
                sidebarDismissOverlay(total: width, drawerWidth: drawerWidth)
            }
        } // ZStack
        .task(id: showsDrawer) {
            // Leaving full screen hands the picker back its pane. Don't leave the drawer
            // "open" behind it, waiting to reappear the next time a board fills the window.
            if !showsDrawer {
                showingSidebar = false
                dragOffset = 0
            }
        }
    }

    // MARK: - Panes (Task a34d0163)

    /// Does the messages pane belong beside the list right now?
    private func showsMessagesPane(columns: Int) -> Bool {
        iPadPaneLayout.showsMessages(columns: columns, viewMode: listViewMode,
                                     listId: selectedListId, boardFullScreen: isBoardFullScreen)
    }

    /// Full screen only means anything while a board is on screen — the flag persists, so a
    /// board you expanded stays expanded, but a list view must never lose its picker to it.
    private var isBoardFullScreen: Bool {
        iPadPaneLayout.isBoardFullScreen(flag: boardFullScreen, viewMode: listViewMode,
                                         selectionId: selectedListId)
    }

    /// List messages, styled to sit beside the list rather than float over it.
    ///
    /// Its hide/show button sits at the pane's inner top corner — the mirror of the list
    /// picker's control on the other side. Hidden, the pane is a rail holding only that button
    /// (`iPadPaneLayout.messagesRailWidth`), so the way back is where the pane was (AITD-485).
    private func messagesPane(listId: String, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                messagesPaneToggle
                Spacer(minLength: 0)
            }
            if messagesPaneHidden {
                Spacer(minLength: 0)
            } else {
                ChatPanelView(listId: listId)
            }
        }
        // Not in a navigation stack, so the window root's ignore left it no keyboard room and its
        // input sat under the docked keyboard (ADEV-963, builds 1756/1757). It keeps the room the
        // app measures, as every stack's screens do.
        .ignoresFloatingKeyboard()
        // Leading, and clipped: content wider than the pane (the chat panel still leaving while
        // the pane shrinks to its rail) used to be centred on the pane, which pushed the button
        // out of the rail and over the list (ADEV-1000). The button belongs to the pane, so it
        // stays at the pane's own edge and nothing of the pane draws outside it.
        .frame(width: width, alignment: .topLeading)
        .clipped()
        .background(themeBackground)
        .overlay(alignment: .leading) { Divider() }
    }

    private var messagesPaneToggle: some View {
        let title = NSLocalizedString(messagesPaneHidden ? "chat.show_messages" : "chat.hide_messages",
                                      comment: "")
        return Button {
            withAnimation(Self.panelAnimation) { messagesPaneHidden.toggle() }
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 18))
                .foregroundColor(Theme.accent)
                .frame(width: iPadPaneLayout.messagesRailWidth, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("messages.togglePane")
    }

    // MARK: - Portrait Layout (Sliding sidebar like iPhone)
    // Portrait mode: sidebar slides in from left when hamburger button is tapped
    // Task list and details slide right to reveal sidebar underneath

    @ViewBuilder
    private func threeColumnPortraitLayout(width: CGFloat, isLandscape: Bool) -> some View {
        let sidebarWidth = iPadPaneLayout.pickerWidth(total: width, columns: 2)
        let showsMessages = showsMessagesPane(columns: 2)
        let panes = iPadPaneLayout.widths(total: width, columns: 2,
                                          showsMessages: showsMessages,
                                          boardFullScreen: isBoardFullScreen,
                                          messagesHidden: messagesPaneHidden,
                                          besideBoard: listViewMode == .board)
        let detailWidth = iPadPaneLayout.detailWidth(total: width, columns: 2,
                                                     showsMessages: showsMessages,
                                                     isFullScreen: detailFullScreen,
                                                     messagesHidden: messagesPaneHidden,
                                                     besideBoard: listViewMode == .board)

        ZStack(alignment: .leading) {
            // Full-screen background
            themeBackground
                .ignoresSafeArea()

            // Sidebar - always rendered underneath, visible when content slides right
            pickerDrawer(width: sidebarWidth)

            // Main content - slides right to reveal sidebar. The task detail is a
            // trailing OVERLAY so the list/board keeps its full width (and doesn't
            // reflow) when a task opens.
            ZStack(alignment: .trailing) {
                // Task List, Settings, or Profile
                if selectedListId == "settings" {
                    NavigationStack {
                        SettingsView(onMenuTap: { openSidebar() })
                            .environmentObject(authManager)
                            .ignoresFloatingKeyboard()
                    }
                    .frame(width: width)
                } else if selectedListId == "profile", let userId = authManager.userId {
                    NavigationStack {
                        UserProfileView(userId: userId, isRootDestination: true)
                            .environmentObject(authManager)
                            .ignoresFloatingKeyboard()
                            .simultaneousGesture(
                                DragGesture(minimumDistance: SidebarDrawer.openSwipeMinDistance)
                                    .onEnded { value in
                                        if isRightwardSwipeGesture(
                                            translationWidth: value.translation.width,
                                            translationHeight: value.translation.height,
                                            predictedEndTranslationWidth: value.predictedEndTranslation.width
                                        ) {
                                            openSidebar()
                                        }
                                    }
                            )
                    }
                    .frame(width: width)
                } else {
                    // Task list + list messages side by side. The picker stays the sliding
                    // drawer here, so it costs no width (a34d0163).
                    HStack(spacing: 0) {
                        iPadTaskListView(
                            selectedListId: $selectedListId,
                            isViewingFromFeatured: $isViewingFromFeatured,
                            featuredList: $featuredList,
                            searchText: $searchText,
                            selectedTask: $selectedTask,
                            onMenuTap: { openSidebar() },
                            onViewModeChange: { listViewMode = $0 }
                        )
                        .frame(width: panes.list)

                        if showsMessages, let listId = selectedListId {
                            messagesPane(listId: listId, width: panes.messages)
                        }
                    }
                    .frame(width: width)
                }

                // Task Detail Panel — sized to the messages pane so details appear OVER the
                // messages and the task list stays visible. With no messages pane it keeps
                // the half-width it has always had. The panel self-styles (rounded card,
                // shadow, clear corners).
                placedDetailPanel(width: width, detailWidth: detailWidth, columns: 2)
            }
            .frame(width: width)
            .environment(\.splitSidebarReveal, revealSwipeAction(columns: 2, isLandscape: isLandscape))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { contentFrame = $0 }
            // Slide the detail overlay (and the board's scroll room) in/out when
            // the selected task changes. The flat list opts out so its selected
            // row highlights instantly.
            .animation(Self.panelAnimation, value: selectedTask?.id)
            .modifier(SlidingPickerChrome(isAvailable: true, isOpen: showingSidebar,
                                          drawerWidth: sidebarWidth, dragOffset: dragOffset,
                                          progress: sidebarProgress(drawerWidth: sidebarWidth)))
            // Swipe left-to-right on the LIST. In PORTRAIT it reveals the sliding
            // sidebar (matches iPhone), closing any open task on the way. In
            // LANDSCAPE there's room for everything, so it only closes the open
            // task to reveal the list — it must NOT pull in the sidebar. A swipe
            // that starts over the open task's panel is handled by the panel's own
            // gesture, so it's excluded here.
            .simultaneousGesture(
                DragGesture(minimumDistance: SidebarDrawer.openSwipeMinDistance)
                    .onEnded { value in
                        guard !showingSidebar else { return }
                        guard isRightwardSwipeGesture(
                            translationWidth: value.translation.width,
                            translationHeight: value.translation.height,
                            predictedEndTranslationWidth: value.predictedEndTranslation.width
                        ) else { return }
                        // Only act for swipes that begin in the list area; the task
                        // detail panel (the trailing pane when open) handles its own.
                        let listWidth = selectedTask != nil ? width - detailWidth : width
                        guard value.startLocation.x < listWidth else { return }
                        if isLandscape && selectedTask != nil {
                            // Landscape WITH a task open: just close it to reveal the
                            // list. Bare — the container animates the panel slide.
                            selectedTask = nil
                        } else {
                            // Otherwise — portrait, or a landscape list/board with no
                            // task open — reveal the sliding sidebar (the "open list
                            // menu" gesture), closing any open task on the way. The
                            // panel slide is driven by the container; only the sidebar
                            // drawer is animated here.
                            selectedTask = nil
                            openSidebar()
                        }
                    }
            )

            // Overlay to capture taps/drags when sidebar is open
            if showingSidebar {
                sidebarDismissOverlay(total: width, drawerWidth: sidebarWidth)
            }
        }
    }

    // MARK: - The sliding list picker (shared by both layouts)

    /// The hamburger: hide or show the 3-column picker pane, or open the drawer (ADEV-879).
    private func menuTap(columns: Int) {
        switch iPadPaneLayout.menuAction(columns: columns, boardFullScreen: isBoardFullScreen) {
        case .togglePane: withAnimation(Self.panelAnimation) { sidebarHidden.toggle() }
        case .openDrawer: openSidebar()
        }
    }

    /// What a left-to-right swipe on the list does here (ADEV-967): the list's own swipe calls it,
    /// as it calls the sidebar on a phone. Nil when the picker is already in view.
    private func revealSwipeAction(columns: Int, isLandscape: Bool) -> (() -> Void)? {
        let reveal = iPadPaneLayout.revealSwipe(columns: columns, boardFullScreen: isBoardFullScreen,
                                                sidebarHidden: sidebarHidden, drawerOpen: showingSidebar,
                                                isLandscape: isLandscape, taskOpen: selectedTask != nil)
        switch reveal {
        case .none: return nil
        case .closeTask: return { selectedTask = nil }
        case .showPane: return { withAnimation(Self.panelAnimation) { sidebarHidden = false } }
        case .openDrawer: return {
            selectedTask = nil
            openSidebar()
        }
        }
    }

    /// Open the picker drawer — the hamburger's action, and the reveal swipe's.
    private func openSidebar() {
        SidebarDrawer.open(animation: Self.drawerAnimation, effects: .live) { showingSidebar = true }
    }

    /// Close it, scrolling it back to the top on the way out so it reopens where it started.
    private func closeSidebar() {
        shouldScrollSidebarToTop = true
        SidebarDrawer.close(animation: Self.drawerAnimation, effects: .live,
                            onSettled: { shouldScrollSidebarToTop = false }) { showingSidebar = false }
    }

    /// The drawer itself, sitting underneath the content that slides off it. One copy: it is the
    /// picker in 2-column and under a full-screen board in 3-column, and the two drifting apart
    /// is how the hamburger came to do nothing on a full-screen board (AITD-388).
    private func pickerDrawer(width: CGFloat) -> some View {
        ZStack {
            themeBackground
                .ignoresSafeArea()

            NavigationStack {
                ListSidebarView(
                    selectedListId: $selectedListId,
                    isViewingFromFeatured: $isViewingFromFeatured,
                    featuredList: $featuredList,
                    searchText: $searchText,
                    shouldScrollToTop: $shouldScrollSidebarToTop,
                    onListTap: { closeSidebar() }
                )
                .environmentObject(authManager)
                .ignoresFloatingKeyboard()
            }
        }
        .frame(width: width)
        // Subtle rise animation synced with drag progress
        .sidebarDrawerRise(progress: sidebarProgress(drawerWidth: width))
    }

    /// The open drawer's close area. Must match `iPadKeyboardAndSwipeUITests`.
    static let drawerDismissIdentifier = "sidebar.drawerDismiss"

    /// While the drawer is open, taps and drags over the content close it instead of reaching
    /// the list — or the board — underneath.
    private func sidebarDismissOverlay(total: CGFloat, drawerWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            // Left side - sidebar area, taps pass through
            Color.clear
                .frame(width: drawerWidth)
                .allowsHitTesting(false)

            // Right side - main content area, captures drags and taps to close
            Color.clear
                .frame(width: total - drawerWidth)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: SidebarDrawer.closeDragMinDistance)
                        .onChanged { value in
                            if !hasScrolledDuringDrag && value.translation.width < 0 {
                                shouldScrollSidebarToTop = true
                                hasScrolledDuringDrag = true
                            }
                            if value.translation.width < 0 {
                                dragOffset = value.translation.width
                            }
                        }
                        .onEnded { value in
                            hasScrolledDuringDrag = false
                            if isDrawerCloseSwipe(
                                translationWidth: value.translation.width,
                                predictedEndTranslationWidth: value.predictedEndTranslation.width
                            ) {
                                withAnimation(Self.drawerAnimation) {
                                    showingSidebar = false
                                    dragOffset = 0
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + SidebarDrawer.settleDelay) {
                                    shouldScrollSidebarToTop = false
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            } else {
                                withAnimation(ReducedMotion.standardSpring()) {
                                    dragOffset = 0
                                }
                                shouldScrollSidebarToTop = false
                            }
                        }
                )
                .onTapGesture { closeSidebar() }
                // VoiceOver's way to close the drawer, and how a UI test sees it is open (ADEV-967).
                .accessibilityElement()
                .accessibilityLabel(NSLocalizedString("actions.close", comment: ""))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(Self.drawerDismissIdentifier)
        }
        .ignoresSafeArea()
    }

    // MARK: - Task Detail Panel

    // Takes the task as a parameter (not read from selectedTask) so that when the
    // panel closes, SwiftUI keeps rendering this content through the slide-out
    // transition instead of it vanishing the instant selectedTask goes nil.
    @ViewBuilder
    private func taskDetailPanel(for task: Task, side: BoardCardCallout.Side, besideCard: Bool,
                                 columns: Int) -> some View {
            // Wrap with theme background and padding to align with task list
            NavigationStack {
                TaskDetailViewNew(
                    task: task,
                    isReadOnly: shouldShowTaskAsReadOnly(task: task),
                    onClose: { selectedTask = nil },
                    isFullScreen: detailFullScreen,
                    onToggleFullScreen: {
                        withAnimation(Self.panelAnimation) { detailFullScreen.toggle() }
                    }
                )
                // Read inside the stack, which does not pass preferences out.
                .onPreferenceChange(SidewaysScrollRegions.self) { sidewaysScrollRegions = $0 }
                // The stack avoids the keyboard on its own; the root's ignore stops at it (ADEV-963).
                .ignoresFloatingKeyboard()
            }
            // The details face, the same one the arrow is filled with (AITD-627).
            .background(TaskDetailsSurface(theme: effectiveTheme))  // Inside the clip only
            .clipShape(RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.detailPanelRadius))
            // The SELECTION outline — the one the selected row wears — not a bare card: the panel
            // unfolds out of that row, as on the Mac and web (AITD-607, register DS7).
            .overlay(RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.detailPanelRadius)
                .stroke(DetailPanelChrome.selectionOutlineColor, lineWidth: DetailPanelChrome.selectionOutlineWidth))
            // The card itself, without the arrow's room or the margins: a tap anywhere else is
            // outside it (ADEV-860). Only the open task's panel reports, not one sliding out.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                if selectedTask?.id == task.id { detailPanelFrame = frame }
            }
            // compositingGroup so the shadow is cached and translated during the
            // slide, not re-rasterized from the clipped alpha every frame.
            .compositingGroup()
            // Shadow on the rounded card; the area outside it (padding + corners)
            // stays clear so the list/board shows through.
            .shadow(color: .black.opacity(0.18), radius: 10, x: side == .trailing ? -4 : 4, y: 0)
            // The arrow on the panel's edge facing the selected row or card points at it and follows
            // it. Drawn over the card, overlapping its edge, so its base merges into the card face
            // and the outline runs on around the notch's two outer edges (the Mac's AITD-302).
            // On a board the card's middle and the corner clearance are the core's (AITD-679).
            .overlay(alignment: side == .trailing ? .topLeading : .topTrailing) {
                GeometryReader { g in
                    let panelFrame = g.frame(in: .global)
                    let onBoard = listViewMode == .board
                    if !onBoard || selectedRowReporter.cardFrame != nil {
                        ZStack {
                            DetailPanelChrome.arrowFill(theme: effectiveTheme).clipShape(DetailPanelArrow())
                            DetailPanelArrowEdges()
                                .stroke(DetailPanelChrome.selectionOutlineColor, lineWidth: DetailPanelChrome.selectionOutlineWidth)
                        }
                        .frame(width: DetailPanelChrome.arrowWidth, height: DetailPanelChrome.arrowHeight)
                        // The notch points left at a row; mirrored, it points right at a card.
                        .scaleEffect(x: side == .trailing ? 1 : -1, y: 1)
                        .position(x: side == .trailing
                                    ? -DetailPanelChrome.arrowWidth / 2 + DetailPanelChrome.arrowOverlap
                                    : g.size.width + DetailPanelChrome.arrowWidth / 2 - DetailPanelChrome.arrowOverlap,
                                  y: onBoard
                                    ? BoardCardCallout.arrowY(card: selectedRowReporter.cardFrame, panel: panelFrame)
                                    : DetailPanelChrome.arrowLocalY(rowMidY: selectedRowReporter.midY,
                                                                    panelOriginY: panelFrame.minY,
                                                                    panelHeight: g.size.height))
                        .animation(DetailPanelChrome.arrowFollowAnimation, value: selectedRowReporter.midY)
                    }
                }
                .accessibilityHidden(true)
            }
            // Room for the arrow between the row or card and the panel. Beside a card exactly the
            // arrow's reach, so its tip lands on the card; the core already keeps the panel off
            // the screen's edges (AITD-679).
            .padding(side == .trailing ? .leading : .trailing,
                     besideCard ? BoardCardCallout.arrowRoom(arrowWidth: DetailPanelChrome.arrowWidth,
                                                            overlap: DetailPanelChrome.arrowOverlap)
                                : DetailPanelChrome.arrowWidth)
            .padding(.top, besideCard ? 0 : 8)      // Top margin (aligns with floating header)
            .padding(.bottom, besideCard ? 0 : 4)   // Bottom margin (aligns with quick add input)
            .padding(.trailing, besideCard ? 0 : iPadPaneLayout.detailEdgeMargin(columns: columns)) // Screen edge
            // Swipe left-to-right on the open task closes it (matches iPhone
            // swipe-back). The detail panel is a side panel on iPad, not a pushed
            // view, so this gesture is what dismisses it. Not from a decision
            // matrix, whose sideways scroll it would otherwise steal (AITD-594).
            .simultaneousGesture(
                DragGesture(minimumDistance: SidebarDrawer.openSwipeMinDistance, coordinateSpace: .global)
                    .onEnded { value in
                        if shouldSwipeCloseTaskPanel(
                            start: value.startLocation,
                            sidewaysScrollRegions: sidewaysScrollRegions,
                            translationWidth: value.translation.width,
                            translationHeight: value.translation.height,
                            predictedEndTranslationWidth: value.predictedEndTranslation.width
                        ) {
                            selectedTask = nil  // container animates the slide-out
                        }
                    }
            )
            .id(task.id) // Force view refresh when task changes
    }


    // MARK: - Helper Methods

    /// Determine if a task should be shown as read-only. The same answer the iPhone list gives
    /// (`TaskListView`): `ListPermissions.isTaskDetailReadOnly`. This used to check only "featured
    /// and not the creator", so a user with no edit right on a shared list got an editable panel
    /// on iPad (ADEV-1034).
    private func shouldShowTaskAsReadOnly(task: Task) -> Bool {
        let viewing = isViewingFromFeatured
            ? featuredList
            : selectedListId.flatMap { id in listService.lists.first { $0.id == id } }
        return ListPermissions.isTaskDetailReadOnly(task, viewing: viewing, knownLists: listService.lists,
                                                    isViewingFromFeatured: isViewingFromFeatured,
                                                    isMyTasks: selectedListId == "my-tasks",
                                                    userId: authManager.userId)
    }
}
