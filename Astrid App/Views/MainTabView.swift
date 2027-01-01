import SwiftUI
import Combine


struct MainTabView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// iPad, or an unfolded foldable phone (AITD-521). See `iPadPaneLayout.usesSplitLayout`.
    private var usesSplitLayout: Bool {
        iPadPaneLayout.usesSplitLayout(
            isPad: UIDevice.current.userInterfaceIdiom == .pad,
            horizontalRegular: horizontalSizeClass == .regular,
            verticalRegular: verticalSizeClass == .regular)
    }
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @StateObject private var authManager = AuthManager.shared
    @StateObject private var listPresenter = ListPresenter.shared
    // Default to My Tasks; a UI test may open on a board (ADEV-1145)
    @State private var selectedListId: String? = UITestSession.opensProjectBoard
        ? ProjectViewRule.selectionId(for: UITestSession.projectBoardId) : "my-tasks"
    @State private var isViewingFromFeatured: Bool = false  // Track if viewing a public list from featured
    @State private var featuredList: TaskList? = nil  // Store the featured list data
    @State private var searchText = ""  // Search text shared between sidebar and task list
    @State private var showSidebar = false
    @State private var dragOffset: CGFloat = 0
    @State private var isShowingTaskDetail = false  // Track if task detail is pushed
    @State private var shouldScrollSidebarToTop = false  // Flag to control sidebar scroll behavior
    @State private var hasScrolledDuringDrag = false  // Track if we've scrolled during current drag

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

    // Solid color version for toolbar backgrounds (toolbarBackground requires ShapeStyle)
    private var themeBackgroundColor: Color {
        switch effectiveTheme {
        case .ocean:
            return Theme.Ocean.bgPrimary  // Cyan
        case .dark:
            return Theme.Dark.bgPrimary  // Dark gray
        case .light:
            return Theme.bgPrimary  // White
        case .auto:
            // Should never reach here since effectiveTheme resolves auto
            return Theme.bgPrimary
        }
    }

    @AppStorage("iPadPortraitMode") private var iPadPortraitMode: String = "twoColumn"
    @State private var isIPadPortrait = false

    var body: some View {
        Group {
            if usesSplitLayout {
                if isIPadPortrait && iPadPortraitMode == "iPhone" {
                    // iPad portrait single-column: use exact iPhone layout
                    iPhoneLayout
                } else {
                    iPadLayout
                }
            } else {
                // iPhone: Use overlay sidebar pattern (like mobile web)
                iPhoneLayout
            }
        }
        .environment(\.usesSplitLayout, usesSplitLayout)
        // Every iPad layout, the iPhone-style portrait one included (ADEV-963).
        .ignoresKeyboardAtWindowRoot()
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            updateIPadOrientation()
        }
        .onAppear { updateIPadOrientation() }
        .withReminderPresentation()
        .listMoveConfirmation(.shared)
        // NOTE: .withTaskPresentation() is now applied inside each NavigationStack
        // in TaskListView to avoid "A navigationDestination was declared outside of
        // any NavigationStack" warning
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            // Navigate to settings in the main content area
            withAnimation(ReducedMotion.drawerSpring()) {
                showSidebar = false
            }
            selectedListId = "settings"
        }
        // Settings deep links (AITD-458). The request is held by the presenter, so one that
        // arrived before this view existed — a cold launch from an email link — is taken on
        // appear. Received on the next main-queue turn: @Published emits before it stores.
        .onReceive(SettingsPresenter.shared.$request.compactMap { $0 }.receive(on: DispatchQueue.main)) { _ in
            guard let panel = SettingsPresenter.shared.takeRequest() else { return }
            withAnimation(ReducedMotion.drawerSpring()) {
                showSidebar = false
            }
            selectedListId = panel
        }
        .onReceive(NotificationCenter.default.publisher(for: .closeSettings)) { _ in
            selectedListId = "my-tasks"
        }
        .onReceive(NotificationCenter.default.publisher(for: .openProfile)) { _ in
            withAnimation(ReducedMotion.drawerSpring()) {
                showSidebar = false
            }
            selectedListId = "profile"
        }
        .onReceive(NotificationCenter.default.publisher(for: .closeProfile)) { _ in
            selectedListId = "my-tasks"
        }
        .onReceive(TaskPresenter.shared.pushed) { _ in
            let selection = TaskPresenter.selection(toShowTaskFrom: selectedListId)
            if selection != selectedListId { selectedListId = selection }
        }
        .onReceive(NotificationCenter.default.publisher(for: .taskDetailDidAppear)) { _ in
            isShowingTaskDetail = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .taskDetailDidDisappear)) { _ in
            isShowingTaskDetail = false
        }
        .onChange(of: selectedListId) { _, selection in listPresenter.selectionChanged(to: selection) }
        // Initial too: an OS notification can ask before this view exists (ADEV-1704).
        .onChange(of: listPresenter.listIdToShow, initial: true) { _, newListId in
            // Handle programmatic list navigation from ListPresenter
            if let listId = newListId {
                AppLog.debug("🔄 [MainTabView] ListPresenter requesting navigation to: \(listId)")

                // Close sidebar if open
                if showSidebar {
                    withAnimation(ReducedMotion.drawerSpring()) {
                        showSidebar = false
                    }
                }

                // Update list selection
                selectedListId = listId
                isViewingFromFeatured = listPresenter.isShowingFeaturedList
                featuredList = listPresenter.featuredListToShow

                // Clear the navigation request
                listPresenter.clearNavigation()
            }
        }
    }

    // MARK: - iPad Orientation Tracking

    private func updateIPadOrientation() {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let orientation = UIDevice.current.orientation
        if orientation.isPortrait {
            isIPadPortrait = true
        } else if orientation.isLandscape {
            isIPadPortrait = false
        }
        // If .unknown/.faceUp/.faceDown, use screen bounds as fallback
        if !orientation.isPortrait && !orientation.isLandscape {
            isIPadPortrait = UIScreen.main.bounds.height > UIScreen.main.bounds.width
        }
    }

    // MARK: - iPhone Layout

    // Calculate animation progress based on sidebar state and drag
    private var sidebarProgress: CGFloat {
        let targetOffset = UIScreen.main.bounds.width * 0.85
        if showSidebar {
            // When open, calculate based on drag offset
            let currentOffset = targetOffset + dragOffset
            return max(0, min(1, currentOffset / targetOffset))
        } else {
            // When closed, calculate based on drag offset from 0
            return max(0, min(1, dragOffset / targetOffset))
        }
    }

    private var iPhoneLayout: some View {
        ZStack(alignment: .leading) {
            // Full-screen background using theme color
            themeBackground
                .ignoresSafeArea()

            // Sidebar - ALWAYS rendered underneath, visible when content slides right
            ZStack {
                // Background gradient layer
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
                    // Each stack avoids the keyboard itself; the root's ignore stops at it (ADEV-963).
                    .ignoresFloatingKeyboard()
                    .toolbarBackground(.visible, for: .navigationBar)
                    .toolbarBackground(themeBackgroundColor, for: .navigationBar)
                }
            }
            .frame(width: UIScreen.main.bounds.width * 0.85)
            // Subtle rise animation - synced with drag progress
            .sidebarDrawerRise(progress: sidebarProgress)

            // Main content - slides to the right to reveal sidebar underneath
            NavigationStack {
                if selectedListId == "settings" {
                    SettingsView(onMenuTap: openSidebar)
                        .environmentObject(authManager)
                        .ignoresFloatingKeyboard()
                } else if selectedListId == "profile", let userId = authManager.userId {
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
                } else if let projectId = ProjectViewRule.projectId(fromSelection: selectedListId) {
                    // A project opened from the sidebar (ADEV-711).
                    // The same open as a list's, haptic included (ADEV-931).
                    ProjectTasksView(projectId: projectId, onMenuTap: openSidebar)
                } else {
                    TaskListView(
                        selectedListId: $selectedListId,
                        isViewingFromFeatured: $isViewingFromFeatured,
                        featuredList: $featuredList,
                        searchText: $searchText,
                        forcePushNavigation: usesSplitLayout,
                        onMenuTap: openSidebar
                    )
                }
            }
            .environment(\.splitSidebarReveal, sidebarReveal)
            .frame(width: UIScreen.main.bounds.width)
            .offset(x: showSidebar ? UIScreen.main.bounds.width * 0.85 + dragOffset : dragOffset)
            // Disabled look when sidebar is visible - muted, faded, inert once nearly open
            .sidebarDrawerContentLook(progress: sidebarProgress)

            // Overlay with FIXED 85/15 split - left passes through, right captures gestures
            if showSidebar {
                HStack(spacing: 0) {
                    // Left 85% - sidebar area, taps pass through to sidebar
                    Color.clear
                        .frame(width: UIScreen.main.bounds.width * 0.85)
                        .allowsHitTesting(false)

                    // Right 15% - task list area, captures drags and taps
                    Color.clear
                        .frame(width: UIScreen.main.bounds.width * 0.15)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: SidebarDrawer.closeDragMinDistance)
                                .onChanged { value in
                                    // Scroll to top on first drag movement
                                    if !hasScrolledDuringDrag && value.translation.width < 0 {
                                        shouldScrollSidebarToTop = true
                                        hasScrolledDuringDrag = true
                                    }

                                    // Dragging left to close
                                    if value.translation.width < 0 {
                                        dragOffset = value.translation.width
                                    }
                                }
                                .onEnded { value in
                                    // Reset drag scroll flag
                                    hasScrolledDuringDrag = false

                                    if isDrawerCloseSwipe(
                                        translationWidth: value.translation.width,
                                        predictedEndTranslationWidth: value.predictedEndTranslation.width
                                    ) {
                                        SidebarDrawer.close(onSettled: { shouldScrollSidebarToTop = false }) {
                                            showSidebar = false
                                            dragOffset = 0
                                        }
                                    } else {
                                        // Snap back to open position - also reset scroll flag
                                        withAnimation(ReducedMotion.standardSpring()) {
                                            dragOffset = 0
                                        }
                                        shouldScrollSidebarToTop = false
                                    }
                                }
                        )
                        .onTapGesture { closeSidebar() }
                }
                .ignoresSafeArea()
            }
        }
    }

    /// Every phone screen's sidebar open: a list's, a project's, Settings' and the profile's
    /// (ADEV-931: the project's had lost its haptic when each screen copied this).
    private func openSidebar() {
        SidebarDrawer.open { showSidebar = true }
    }

    /// On an iPad set to this single column the list's and the board's swipes ask the shell what to
    /// reveal, and this shell has the sidebar (ADEV-1145). A phone never reads it.
    private var sidebarReveal: (() -> Void)? {
        if showSidebar { return nil }
        return { openSidebar() }
    }

    /// Close it, scrolling it back to the top on the way out so it reopens where it started.
    private func closeSidebar() {
        shouldScrollSidebarToTop = true
        SidebarDrawer.close(onSettled: { shouldScrollSidebarToTop = false }) { showSidebar = false }
        #if DEBUG
        SidebarMotionTrace.didClose(reopen: openSidebar)
        #endif
    }

    // MARK: - iPad Layout

    private var iPadLayout: some View {
        // Use custom 3-column/2-column layout for iPad
        iPadTaskManagerView(
            selectedListId: $selectedListId,
            isViewingFromFeatured: $isViewingFromFeatured,
            featuredList: $featuredList
        )
        .environmentObject(authManager)
    }
}

#Preview {
    MainTabView()
}
