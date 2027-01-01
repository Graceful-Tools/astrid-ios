import SwiftUI

@main
struct AstridApp: App {
    /// Answers which way the app may face (ADEV-233): upright, unless a full-screen grid asks.
    @UIApplicationDelegateAdaptor(AstridAppDelegate.self) private var appDelegate
    @StateObject private var authManager = AuthManager.shared
    @StateObject private var notificationPromptManager = NotificationPromptManager.shared
    @StateObject private var reviewPromptManager = ReviewPromptManager.shared
    @ObservedObject private var connectionModeManager = ConnectionModeManager.shared
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @Environment(\.scenePhase) private var scenePhase

    init() {
        FeatureFlagService.recordAppLaunch()
        AppLog.debug("🚀 [AstridApp] App launching...")
        #if DEBUG
        UITestFingerMarker.startIfAsked()
        #endif
        AppLog.debug("📍 [AstridApp] Init started - about to configure app...")

        // Configure localization FIRST before any UI strings are loaded
        configureLocalization()

        configureAppearance()
        configureLogs()
        AppLog.debug("📍 [AstridApp] About to configure OAuth...")
        AppLog.debug("📍 [AstridApp] OAuth configuration complete")

        // Initialize ReminderPresenter SYNCHRONOUSLY before configuring notifications
        // This ensures it's ready to handle notification taps during cold start
        AppLog.debug("🔔 [AstridApp] Initializing ReminderPresenter...")
        _ = ReminderPresenter.shared
        AppLog.debug("✅ [AstridApp] ReminderPresenter initialized and ready")

        configureNotifications()
        configureBadgeManagement()
        validateAppGroupAccess()
        if let title = UITestSession.sharePayload(arguments: ProcessInfo.processInfo.arguments) {
            // Stands in for the Share Extension in a UI test (AITD-542). Each run signs in a new
            // account, so the share must not carry the last run's (ADEV-1655).
            ShareDataManager.shared.ownerId = nil
            try? ShareDataManager.shared.saveSharedTask(UITestSession.sharePayloadTask(title: title))
        }

        // Register background tasks (skipped in test environment)
        BackgroundSyncHandler.shared.registerBackgroundTasks()

        // Warm up services that are commonly accessed on first task add
        // This moves initialization from first-use to app startup, eliminating latency
        warmUpServices()

        AppLog.debug("✅ [AstridApp] Init complete")
    }

    /// Warm up commonly-used services during app startup to eliminate first-use latency
    /// This runs on a background thread to not block UI, but completes before user interaction
    private func warmUpServices() {
        AppLog.debug("⚡️ [AstridApp] Starting service warm-up...")
        let start = CFAbsoluteTimeGetCurrent()

        // Load the smart parser's keyword tables in the core (synchronous, fast)
        SmartTaskParser.warmUp()

        // Start the GitHub sync worker (observers + status). No-op until the
        // user connects GitHub and links a list.
        _Concurrency.Task { @MainActor in
            await GitHubSyncService.shared.refreshStatus()
            GitHubSyncService.shared.scheduleSync()
        }

        // Touch singletons to trigger their initialization
        // These load from UserDefaults (synchronous) and fetch from server (background)
        _Concurrency.Task.detached(priority: .userInitiated) {
            // Touch services on background thread to trigger initialization
            // UserSettingsService and MyTasksPreferencesService both:
            // 1. Load from UserDefaults (fast, synchronous) - prevents first-use blocking
            // 2. Fetch from server (async, background) - updates in background
            _ = await UserSettingsService.shared.settings
            _ = await MyTasksPreferencesService.shared.preferences

            // Warm the autocorrect/spell engine invisibly (no keyboard, runs once).
            // Replaces the old hidden-text-field pre-warm that visibly flashed the
            // keyboard open/closed on every app open. UITextChecker is MainActor-
            // isolated, so hop to the main actor for the (cheap, one-shot) warm.
            await MainActor.run { KeyboardEngineWarmer.warmOnce() }

            let elapsed = CFAbsoluteTimeGetCurrent() - start
            AppLog.debug("⚡️ [AstridApp] Service warm-up completed in \(String(format: "%.3f", elapsed))s")
        }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // The web keyboard check (ADEV-984): the web app in place of the native one, so the
            // native quick add never takes the keyboard. Debug and UI-test runs only.
            if let check = WebKeyboardCheck.configuration(arguments: ProcessInfo.processInfo.arguments,
                                                          cookie: UITestSession.injectedCookie,
                                                          serverBaseURL: Constants.API.baseURL) {
                WebKeyboardCheckView(configuration: check)
            } else {
                rootView
            }
            #else
            rootView
            #endif
        }
    }

    private var rootView: some View {
            contentView
                .preferredColorScheme(themeMode.colorScheme)
                // "A new Astrid is ready" (AITD-383). Silent unless the backend says otherwise,
                // and silent entirely until astrid-web serves /api/v1/app-version.
                .appUpdateReminder()
                // "What is it waiting for?" when a move into Waiting needs a condition (AITD-631).
                .waitingConditionPrompt()
                .onAppear {
                    AppLog.debug("👁️ [AstridApp] Root view appeared")
                    AppLog.debug("🎨 [AstridApp] Theme mode: \(themeMode.displayName)")
                    // Set UIKit window override to match theme
                    updateWindowUserInterfaceStyle(for: themeMode)
                    _Concurrency.Task {
                        // Try to restore local user first (offline-only mode)
                        if connectionModeManager.restoreLocalUserIfNeeded() {
                            AppLog.debug("✅ [AstridApp] Restored local user - skipping network auth check")
                            return
                        }

                        // Check authentication (non-blocking for offline mode)
                        await authManager.checkAuthentication()

                        // Only proceed with network operations if authenticated
                        guard authManager.isAuthenticated else {
                            AppLog.debug("⚠️ [AstridApp] Not authenticated - skipping network operations")
                            return
                        }

                        // Skip network operations for offline-only mode
                        if connectionModeManager.currentMode == .offlineOnly {
                            AppLog.debug("📴 [AstridApp] Offline-only mode - skipping network operations")
                            await updateAppBadge()
                            return
                        }

                        // Feature configuration is deliberately outside the
                        // launch path. First-ever launch never fetches; later
                        // launches refresh after the root view has rendered.
                        let featureUserId = authManager.currentUser?.id
                        _Concurrency.Task(priority: .utility) { @MainActor in
                            try? await _Concurrency.Task.sleep(nanoseconds: 250_000_000)
                            await FeatureFlagService.shared.refreshIfStale(userId: featureUserId)
                            if FeatureFlagService.shared.isEnabled(.googleTasks) {
                                await GoogleTasksSyncService.shared.refreshStatus()
                                GoogleTasksSyncService.shared.scheduleSync()
                            }
                        }

                        // Pushes and reminder emails in the app's language (AITD-663). A no-op
                        // unless it changed since this account's server was last told.
                        _Concurrency.Task(priority: .utility) { @MainActor in
                            await ServerLocaleSync.shared.syncIfNeeded()
                        }

                        // Process any pending shared tasks from Share Extension
                        await processSharedTasks()

                        // Update badge when app becomes foreground
                        await updateAppBadge()
                    }
                }
                .onChange(of: themeMode) { oldValue, newValue in
                    AppLog.debug("🎨 [AstridApp] Theme changed: \(oldValue.displayName) -> \(newValue.displayName)")
                    // Update UIKit window override when theme changes
                    updateWindowUserInterfaceStyle(for: newValue)
                }
                .onChange(of: authManager.isAuthenticated) { oldValue, newValue in
                    AppLog.debug("📡 [AstridApp] Auth changed: \(oldValue) -> \(newValue)")
                    _Concurrency.Task {
                        if newValue {
                            // Signed in: live updates now rather than on the core's retry.
                            await reviveLiveUpdates()

                            // Shares made while signed out (ADEV-1656).
                            await processSharedTasks()

                            // A new account's server has not been told the language (AITD-663).
                            await ServerLocaleSync.shared.syncIfNeeded()

                            // Prompt new users to enable push notifications
                            // Small delay to let the main UI appear first
                            try? await _Concurrency.Task.sleep(nanoseconds: 1_000_000_000)
                            await NotificationPromptManager.shared.checkAndPromptAfterDateSet()

                            // Check if we should prompt for app review
                            // Wait longer to let user engage with the app first
                            try? await _Concurrency.Task.sleep(nanoseconds: 5_000_000_000)
                            await ReviewPromptManager.shared.checkAndPromptForReview()
                        }
                        // Signed out: the core dropped its live stream as part of signing out.
                        // The share sheet must not offer the last person's lists (ADEV-962).
                        else { publishShareComposer() }
                    }
                }
                .onChange(of: scenePhase) { oldPhase, newPhase in
                    if newPhase == .active {
                        AppLog.debug("📱 [AstridApp] App became active - refreshing image cache")
                        // Clear memory cache so images reload fresh from server
                        // This ensures web-updated images show on iOS
                        ImageCache.shared.clearMemoryCache()

                        // A suspended app's stream is dead whatever it looks like: start it over.
                        _Concurrency.Task {
                            await reviveLiveUpdates()
                        }

                        // Something shared while the app was suspended is a task now, not at the
                        // next launch (ADEV-1656).
                        _Concurrency.Task {
                            await processSharedTasks()
                        }

                        // Check for review prompt when app becomes active (good time to ask)
                        _Concurrency.Task {
                            await ReviewPromptManager.shared.checkAndPromptForReview()
                        }
                    } else if newPhase == .background {
                        AppLog.debug("📱 [AstridApp] App went to background - scheduling sync")
                        // Schedule background sync to complete pending operations
                        BackgroundSyncHandler.shared.scheduleBackgroundSync()
                        // A share happens while the app is away: leave the extension core's
                        // share composer for the lists as they are now (ADEV-962).
                        publishShareComposer()
                        if let title = UITestSession.sharePayload(
                            arguments: ProcessInfo.processInfo.arguments,
                            named: UITestSession.backgroundSharePayloadArgument) {
                            try? ShareDataManager.shared.saveSharedTask(UITestSession.sharePayloadTask(title: title))
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .networkDidBecomeAvailable)) { _ in
                    _Concurrency.Task { await processSharedTasks() }
                }
                .alert("Enable Push Notifications", isPresented: $notificationPromptManager.showPromptAlert) {
                    Button("Not Now", role: .cancel) { }
                    Button("Enable") {
                        _Concurrency.Task {
                            _ = await notificationPromptManager.requestNotificationPermission()
                        }
                    }
                } message: {
                    Text("Please enable push notifications so I can help remind you to get things done!")
                }
                .alert("Notifications Disabled", isPresented: $notificationPromptManager.showSettingsPrompt) {
                    Button("Not Now", role: .cancel) { }
                    Button("Open Settings") {
                        notificationPromptManager.openSettings()
                    }
                } message: {
                    Text("Push notifications are disabled. Please enable them in Settings so I can help remind you to get things done!")
                }
                .alert("Loving Astrid?", isPresented: $reviewPromptManager.showLovePrompt) {
                    Button("Not really") {
                        reviewPromptManager.handleNoLoveResponse()
                    }
                    Button("Yes, I love it!") {
                        _Concurrency.Task {
                            await reviewPromptManager.handleLoveResponse()
                        }
                    }
                } message: {
                    Text("Do you love using Astrid? We'd love to hear from you!")
                }
                .alert("Help Us Improve", isPresented: $reviewPromptManager.showFeedbackPrompt) {
                    Button("Maybe Later", role: .cancel) { }
                    Button("Report an Issue") {
                        reviewPromptManager.openFeedbackForm()
                    }
                    Button("Send Feedback") {
                        reviewPromptManager.openSupportEmail()
                    }
                } message: {
                    Text("We're sorry to hear that. Would you like to report an issue or send us feedback?")
                }
    }

    @ViewBuilder
    private var contentView: some View {
        ZStack {
            // Ocean theme background
            if themeMode == .ocean {
                Theme.Ocean.bgPrimary
                    .ignoresSafeArea()
            }

            if authManager.isCheckingAuth {
                // Show splash screen while checking authentication
                let _ = print("🌊 [AstridApp] Checking auth - showing SplashView")
                SplashView()
            } else if shouldShowWelcome {
                // First-run: show welcome screen with choice
                let _ = print("👋 [AstridApp] First run - showing WelcomeChoiceView")
                WelcomeChoiceView()
                    .environmentObject(authManager)
            } else if authManager.isAuthenticated {
                let _ = print("✅ [AstridApp] User authenticated - showing MainTabView")
                MainTabView()
                    .environmentObject(authManager)
            } else {
                let _ = print("🔐 [AstridApp] User not authenticated - showing LoginView")
                LoginView()
                    .environmentObject(authManager)
            }
        }
        // App-wide write-failure surface, as MacAuthGateView has had since task 8a5f3066.
        // Which writes reach it, and why a queued one stays quiet, is in AppActions.swift
        // (AITD-406, ADEV-1590).
        .overlay { AppErrorBanner() }
        .onOpenURL { url in
            DeepLinkManager.shared.handleURL(url)
        }
    }

    /// Whether to show the welcome screen (first-run experience)
    private var shouldShowWelcome: Bool {
        // Show welcome if:
        // 1. Not authenticated
        // 2. No local user exists
        // 3. Never shown welcome before
        !authManager.isAuthenticated &&
        !connectionModeManager.hasLocalUser &&
        !UserDefaults.standard.bool(forKey: "hasSeenWelcome")
    }

    private func configureLocalization() {
        AppLog.debug("🌍 [AstridApp] Configuring localization...")
        // Apply intelligent locale-based language selection
        // This checks device locale and preferred languages to select the best match
        // Example: US user with Spanish preference (es-US) will get Spanish (es) not English (en)
        LocalizationManager.shared.applyIntelligentLocale()
        AppLog.debug("✅ [AstridApp] Localization configured")
    }

    private func configureAppearance() {
        AppLog.debug("🎨 [AstridApp] Configuring appearance...")

        // Create adaptive UIColors that respond to dark mode
        // Ocean theme uses same headers as light mode
        let headerBg = UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark
                ? UIColor(Theme.Dark.headerBg)
                : UIColor(Theme.bgSecondary)
        }

        let textColor = UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark
                ? UIColor(Theme.Dark.textPrimary)
                : UIColor(Theme.textPrimary)
        }

        let borderColor = UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark
                ? UIColor(Theme.Dark.border)
                : UIColor(Theme.border)
        }

        // Configure list/table view backgrounds to be transparent for ocean theme
        // This allows the cyan ocean background to show through
        let listBg = UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark
                ? UIColor(Theme.Dark.bgSecondary)
                : UIColor.clear  // Transparent for light/ocean themes
        }

        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = headerBg
        appearance.titleTextAttributes = [.foregroundColor: textColor]
        appearance.largeTitleTextAttributes = [.foregroundColor: textColor]

        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance

        // Configure list appearance with adaptive colors
        // Use transparent background for light mode to allow ocean theme to show through
        UITableView.appearance().backgroundColor = listBg
        UITableView.appearance().separatorColor = borderColor
    }

    private func configureLogs() {
        AppLog.debug("📋 [AstridApp] Logging configured")
        AppLog.debug("📋 [AstridApp] Base URL: \(Constants.API.baseURL)")
        AppLog.debug("📋 [AstridApp] Environment: \(Constants.API.environment)")
    }

    private func configureNotifications() {
        AppLog.debug("🔔 [AstridApp] Configuring notifications...")
        _Concurrency.Task { @MainActor in
            NotificationManager.shared.registerNotificationCategories()
            // Register timer notification category for background timer completion
            TimerBackgroundManager.shared.registerTimerNotificationCategory()
        }
    }

    private func configureBadgeManagement() {
        AppLog.debug("📛 [AstridApp] Initializing badge management...")
        // Initialize BadgeManager singleton
        _ = BadgeManager.shared
        AppLog.debug("✅ [AstridApp] Badge management configured")
    }

    private func validateAppGroupAccess() {
        AppLog.debug("🔐 [AstridApp] Validating App Group access...")
        if ShareDataManager.shared.validateAppGroupAccess() {
            AppLog.debug("✅ [AstridApp] App Group access validated")
        } else {
            AppLog.debug("⚠️ [AstridApp] App Group not configured - Share Extension will not work")
        }
    }

    @MainActor private func publishShareComposer() {
        ComposerRule.publishShareComposer(
            lists: ListService.shared.lists,
            currentUserId: authManager.isAuthenticated ? AuthManager.shared.userId : nil)
    }

    /// Collect what the Share Extension left. Needs no connection: the tasks and their files are
    /// journaled. A share made without an account waits for one, as it always has.
    private func processSharedTasks() async {
        guard authManager.isAuthenticated, connectionModeManager.currentMode != .offlineOnly else {
            AppLog.debug("⚠️ [AstridApp] Not signed in - skipping shared tasks processing")
            return
        }
        await SharedTaskInbox.shared.drain()
    }

    private func updateAppBadge() async {
        AppLog.debug("📛 [AstridApp] Updating app badge...")
        let taskService = TaskService.shared
        await BadgeManager.shared.updateBadge(with: taskService.tasks)
    }

    private func reviveLiveUpdates() async {
        guard authManager.isAuthenticated else { return }
        // Only with a real server session (not local-only mode).
        guard (try? KeychainService.shared.getSessionCookie()) != nil else { return }

        // The core keeps its live stream connected while signed in; this only says "now".
        // Writes queued before signing in, or across an expiry, go now; the stream starts over.
        AppCore.shared.networkRestored()
    }

    /// Updates all UIKit windows to use the specified user interface style
    /// This ensures UIKit components (navigation bars, etc.) respect the app's theme
    private func updateWindowUserInterfaceStyle(for theme: ThemeMode) {
        let style: UIUserInterfaceStyle
        switch theme {
        case .ocean, .light:
            style = .light
        case .dark:
            style = .dark
        case .auto:
            style = .unspecified  // Follow system
        }

        // Update all connected scenes' windows
        for scene in UIApplication.shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene {
                for window in windowScene.windows {
                    window.overrideUserInterfaceStyle = style
                    AppLog.debug("🎨 [AstridApp] Window override set to: \(style.rawValue) (\(theme.displayName))")
                }
            }
        }
    }
}
