import SwiftUI
import Contacts

struct SettingsView: View {
    @ThemedPalette private var palette
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var authManager: AuthManager
    var onMenuTap: (() -> Void)?
    @State private var showingSignOutAlert = false
    @State private var isReady = false

    // Debug mode toggles (stored in UserDefaults like web app)
    @AppStorage("toast-debug-mode") private var toastDebugMode = false
    @AppStorage("reminder-debug-mode") private var reminderDebugMode = false
    @State private var outboxStats: JournalStats?
    @StateObject private var featureFlags = FeatureFlagService.shared
    @StateObject private var serverCapabilities = ServerCapabilityService.shared
    /// The page a settings deep link asked for (AITD-458).
    @ObservedObject private var presenter = SettingsPresenter.shared


    var body: some View {
        ZStack {
            // Theme background
            Color.clear.themedBackgroundPrimary()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Floating header
                FloatingTextHeader(NSLocalizedString("settings", comment: ""), icon: "gearshape", showBackButton: true, onBack: {
                    NotificationCenter.default.post(name: .closeSettings, object: nil)
                })
                    .padding(.top, Theme.spacing8)

                // Content — defer heavy sections until after navigation animation
                List {
                if !isReady {
                    // Lightweight placeholder so the view pushes instantly
                    Section {
                        Color.clear.frame(height: 0)
                    }
                } else {
                    // Your profile. The sidebar's user card leads here now rather than to the
                    // profile (AITD-493), so the profile is a row of the screen it opens.
                    if !authManager.isLocalOnlyMode, let user = authManager.currentUser {
                        Section {
                            NavigationLink(destination: LazyView { UserProfileView(userId: user.id) }) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(user.displayName)
                                        Text(NSLocalizedString("profile.title", comment: "Profile"))
                                            .font(Theme.Typography.caption1())
                                            .foregroundColor(palette.textSecondary)
                                    }
                                } icon: {
                                    Image(systemName: "person.crop.circle")
                                        .foregroundColor(Theme.accent)
                                }
                            }
                            .accessibilityIdentifier("settings.profile")
                        }
                    }

                    // Sync section
                    SettingsSyncSection()

                // Features section
                Section(NSLocalizedString("features", comment: "")) {
                    NavigationLink(destination: LazyView { ReminderSettingsView() }) {
                        Label(NSLocalizedString("reminders", comment: ""), systemImage: "bell")
                    }
                    // Add and edit projects (ADEV-357), only where Project Mode is on.
                    if ProjectsSettings.isShown(offered: ListProjectControl.isOffered(
                        deploymentShips: serverCapabilities.capabilities.product.projectMode,
                        flagEnabled: featureFlags.isEnabled(.projectMode))) {
                        NavigationLink(destination: LazyView { ProjectsSettingsView() }) {
                            Label(NSLocalizedString("project_mode.projects_heading", comment: ""), systemImage: "rectangle.3.group")
                        }
                        .accessibilityIdentifier("settings.projects")
                    }
                }

                // Exploratory Features section
                Section(NSLocalizedString("exploratory_features", comment: "")) {
                    // One entry for agents and connections (ADEV-442), as on web.
                    NavigationLink(destination: LazyView { AgentHubView() }) {
                        Label(AgentConnectionsCopy.title, systemImage: "cpu")
                    }
                    .accessibilityIdentifier("settings.agents")

                    NavigationLink(destination: LazyView { AppleRemindersSettingsView() }) {
                        Label {
                            Text(NSLocalizedString("apple_reminders", comment: ""))
                        } icon: {
                            Image(systemName: "checklist")
                                .foregroundColor(Theme.accent)
                        }
                    }

                    // Hidden when the deployment does not offer GitHub Issues sync —
                    // its routes 404 there. Task 97208a72.
                    if serverCapabilities.capabilities.sync.githubIssues {
                        NavigationLink(destination: LazyView { GitHubSyncSettingsView() }) {
                            Label {
                                Text("GitHub Issues")
                            } icon: {
                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    .foregroundColor(palette.categoryPurpleInk)
                            }
                        }
                    }

                    // Server capability first: no runtime rollout flag can enable a
                    // service the deployment does not ship.
                    if serverCapabilities.capabilities.sync.googleTasks && featureFlags.isEnabled(.googleTasks) {
                        NavigationLink(destination: LazyView { GoogleTasksSettingsView() }) {
                            Label {
                                Text("Google Tasks")
                            } icon: {
                                Image(systemName: "checkmark.circle.badge.questionmark")
                                    .foregroundColor(.green)
                            }
                        }
                    }
                }

                // Preferences section
                    SettingsPreferencesSection()

                // Contacts section
                    SettingsContactsSection()

                // Debug settings (matching web app)
                // Outbox soak controls — visible in TestFlight (Release) too, so
                // the dual-write can be verified by testers, not just DEBUG builds.
                Section(NSLocalizedString("settings.subtasks.title", comment: "Sub tasks")) {
                    Picker(NSLocalizedString("settings.subtasks.display", comment: "Show sub tasks"),
                           selection: Binding(
                               get: { UserSettingsService.shared.settings.subtaskDisplay ?? "indented" },
                               set: { newValue in
                                   var s = UserSettingsService.shared.settings
                                   s.subtaskDisplay = newValue
                                   UserSettingsService.shared.updateSettings(s)
                               }
                           )) {
                        Text(NSLocalizedString("settings.subtasks.indented", comment: "In lists, indented"))
                            .tag("indented")
                        Text(NSLocalizedString("settings.subtasks.under_parent", comment: "Inside parent task only"))
                            .tag("under_parent")
                    }
                    .tint(Theme.accent)
                }

                Section("Outbox") {
                    // Health readout from the core's journal: a refused write is a dropped one.
                    if let s = outboxStats {
                        HStack {
                            Label {
                                Text("\(s.completed) synced · \(s.pending + s.running) in-flight · \(s.failed) dropped")
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            } icon: {
                                Image(systemName: s.isHealthy ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                    .foregroundColor(s.isHealthy ? .green : .orange)
                            }
                            Spacer()
                            Button("Refresh") { _Concurrency.Task { outboxStats = await JournalStats.load() } }
                                .font(Theme.Typography.caption2())
                                .foregroundColor(Theme.accent)
                        }
                        .task { outboxStats = await JournalStats.load() }

                        // Why did entries drop? The journal keeps refused writes with their reason.
                        ForEach(s.deadLetters, id: \.self) { letter in
                            Text("\(letter.kind): \(letter.error ?? "unknown error")")
                                .font(Theme.Typography.caption2())
                                .foregroundColor(.orange)
                                .lineLimit(3)
                                .textSelection(.enabled)
                        }

                        // Recovery: give refused writes another go (e.g. after an outage or a
                        // permission that has since been fixed).
                        if s.failed > 0 {
                            Button("Retry dropped writes") {
                                _Concurrency.Task {
                                    await JournalStats.retryDropped()
                                    outboxStats = await JournalStats.load()
                                }
                            }
                            .font(Theme.Typography.caption2())
                            .foregroundColor(Theme.accent)
                        }
                    } else {
                        Button("Load Outbox stats") {
                            _Concurrency.Task { outboxStats = await JournalStats.load() }
                        }
                        .font(Theme.Typography.caption2())
                        .foregroundColor(Theme.accent)
                    }
                }

                #if DEBUG
                Section(NSLocalizedString("debug.settings", comment: "")) {
                    NavigationLink(destination: ServerSettingsView()) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NSLocalizedString("debug.server_config", comment: ""))
                                .font(Theme.Typography.body())
                                .foregroundColor(palette.textPrimary)
                            Text(String(format: NSLocalizedString("debug.current_server_with_url", comment: ""), Constants.API.baseURL))
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.textSecondary)
                        }
                    }

                    Toggle(isOn: $toastDebugMode) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NSLocalizedString("debug.toast_debug_mode", comment: ""))
                                .font(Theme.Typography.body())
                                .foregroundColor(palette.textPrimary)
                            Text(NSLocalizedString("debug.toast_debug_desc", comment: ""))
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.textSecondary)
                        }
                    }
                    .tint(Theme.accent)

                    Toggle(isOn: $reminderDebugMode) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NSLocalizedString("debug.reminder_debug_mode", comment: ""))
                                .font(Theme.Typography.body())
                                .foregroundColor(palette.textPrimary)
                            Text(NSLocalizedString("debug.reminder_debug_desc", comment: ""))
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.textSecondary)
                        }
                    }
                    .tint(Theme.accent)
                }

                Section(NSLocalizedString("debug.test_prompts", comment: "")) {
                    Button {
                        triggerLovePrompt()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Brand.localized("debug.test_love_prompt"))
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                                Text(NSLocalizedString("debug.test_love_prompt_desc", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "heart.fill")
                                .foregroundColor(.pink)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        resetPromptTracking()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NSLocalizedString("debug.reset_prompt_tracking", comment: ""))
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                                Text(NSLocalizedString("debug.reset_prompt_tracking_desc", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "arrow.counterclockwise")
                                .foregroundColor(Theme.accent)
                        }
                    }
                    .buttonStyle(.plain)
                }
                #endif

                // Account section
                Section(NSLocalizedString("account", comment: "")) {
                    NavigationLink(destination: LazyView { AccountSettingsView() }) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NSLocalizedString("account_access", comment: ""))
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                                Text(NSLocalizedString("profile.account_access_full_desc", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "person.circle")
                                .foregroundColor(Theme.accent)
                        }
                    }
                    SettingsServerRows()
                }

                // App info
                Section(NSLocalizedString("about", comment: "")) {
                    HStack {
                        Text(NSLocalizedString("version", comment: ""))
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                            .foregroundColor(palette.textSecondary)
                    }

                    HStack {
                        Text(NSLocalizedString("build", comment: ""))
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")
                            .foregroundColor(palette.textSecondary)
                    }
                }

                // Sign out (for signed-in users) or Create Account (for local users)
                if authManager.isLocalOnlyMode {
                    Section {
                        NavigationLink(destination: SignInPromptView().environmentObject(authManager)) {
                            HStack {
                                Spacer()
                                Label(NSLocalizedString("auth.create_account", comment: ""), systemImage: "person.crop.circle.badge.plus")
                                    .foregroundColor(Theme.accent)
                                Spacer()
                            }
                        }
                    } footer: {
                        Text(NSLocalizedString("auth.create_account_footer", comment: ""))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(palette.textSecondary)
                    }
                } else {
                    Section {
                        Button(role: .destructive) {
                            showingSignOutAlert = true
                        } label: {
                            HStack {
                                Spacer()
                                Label(NSLocalizedString("sign_out", comment: ""), systemImage: "rectangle.portrait.and.arrow.right")
                                Spacer()
                            }
                        }
                        .accessibilityIdentifier("account.destructive.signOut")
                    }
                }
                } // end isReady else
                }
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .onAppear {
                    if !isReady {
                        // Defer content load until after push animation completes
                        DispatchQueue.main.async { isReady = true }
                    }
                }
            }
        }
        .navigationBarHidden(true)
        // A settings deep link's page, pushed on this stack (AITD-458).
        .navigationDestination(item: $presenter.page) { page in
            SettingsPageView(page: page)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: SidebarDrawer.openSwipeMinDistance)
                .onEnded { value in
                    if isRightwardSwipeGesture(
                        translationWidth: value.translation.width,
                        translationHeight: value.translation.height,
                        predictedEndTranslationWidth: value.predictedEndTranslation.width
                    ) {
                        onMenuTap?()
                    }
                }
        )
        .task {
            // Settings is an explicit, post-launch control surface. Refreshing
            // here makes newly granted exploratory features visible immediately
            // without adding network work to startup; cached state remains in
            // place when the device is offline.
            await featureFlags.refreshIfStale(force: true)
            await serverCapabilities.refresh()
        }
        .alert(NSLocalizedString("sign_out", comment: ""), isPresented: $showingSignOutAlert) {
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { }
            Button(NSLocalizedString("sign_out", comment: ""), role: .destructive) {
                _Concurrency.Task {
                    try? await authManager.signOut()
                }
            }
            .accessibilityIdentifier("account.destructive.signOutConfirm")
        } message: {
            Text(NSLocalizedString("are_you_sure_sign_out", comment: ""))
        }
    }

    #if DEBUG
    private func openTestFlightFeedback() {
        // Open TestFlight app to send feedback
        // itms-beta:// opens TestFlight directly
        if let url = URL(string: "itms-beta://") {
            UIApplication.shared.open(url)
        }
    }

    private func triggerLovePrompt() {
        ReviewPromptManager.shared.showLovePrompt = true
    }

    private func resetPromptTracking() {
        ReviewPromptManager.shared.resetPromptTracking()
    }
    #endif
}

// MARK: - Extracted Sections (isolate @ObservedObject re-renders)

/// The server this account is on, when it is not the build's own, and the way back (ADEV-118).
private struct SettingsServerRows: View {
    @ThemedPalette private var palette
    @State private var confirming = false
    private var switcher: ServerSwitcher { .shared }

    var body: some View {
        if switcher.isCustom {
            HStack {
                Label {
                    Text(NSLocalizedString("server.settings_title", comment: ""))
                        .foregroundColor(palette.textPrimary)
                } icon: {
                    Image(systemName: "server.rack")
                        .foregroundColor(Theme.accent)
                }
                Spacer()
                Text(switcher.currentHost)
                    .foregroundColor(palette.textSecondary)
                    .accessibilityIdentifier("settings.server")
            }
            if !switcher.isLocked {
                switchBackButton
            }
        }
    }

    private var switchBackButton: some View {
        Button(role: .destructive) {
            confirming = true
        } label: {
            Text(String(format: NSLocalizedString("server.use_brand", comment: ""), Brand.appName))
        }
        .alert(String(format: NSLocalizedString("server.switch_back_confirm", comment: ""), Brand.appName),
               isPresented: $confirming) {
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
            Button(NSLocalizedString("server.switch_back", comment: ""), role: .destructive) {
                _Concurrency.Task { await switcher.use(nil) }
            }
        } message: {
            Text(String(format: NSLocalizedString("server.switch_back_message", comment: ""), switcher.currentHost))
        }
    }
}


/// Sync section — only re-renders when SyncManager publishes
private struct SettingsSyncSection: View {
    @ThemedPalette private var palette
    @ObservedObject private var syncManager = SyncManager.shared

    var body: some View {
        Section(NSLocalizedString("sync", comment: "")) {
            HStack {
                Label(NSLocalizedString("last_sync", comment: ""), systemImage: "arrow.triangle.2.circlepath")
                    .foregroundColor(palette.textPrimary)
                Spacer()
                if let lastSync = syncManager.lastSyncDate {
                    Text(lastSync, style: .relative)
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)
                } else {
                    Text(NSLocalizedString("never", comment: ""))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)
                }
            }

            Button {
                _Concurrency.Task {
                    try? await syncManager.performFullSync()
                }
            } label: {
                HStack {
                    Label(NSLocalizedString("sync_now", comment: ""), systemImage: "arrow.clockwise")
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    if syncManager.isSyncing {
                        ProgressView()
                    }
                }
            }
            .disabled(syncManager.isSyncing)
        }
    }
}

/// Preferences section — only re-renders when UserSettingsService publishes
private struct SettingsPreferencesSection: View {
    @ThemedPalette private var palette
    @ObservedObject private var userSettings = UserSettingsService.shared
    /// Voice add-task (ADEV-745): a device-local switch for the quick-add mic.
    @AppStorage(VoiceAdd.enabledKey) private var voiceAddEnabled = true

    var body: some View {
        Section(NSLocalizedString("preferences", comment: "")) {
            NavigationLink(destination: LazyView { AppearanceSettingsView() }) {
                Label(NSLocalizedString("appearance", comment: ""), systemImage: "paintbrush")
            }

            NavigationLink(destination: LazyView { LanguageSettingsView() }) {
                HStack {
                    Label(NSLocalizedString("language", comment: ""), systemImage: "globe")
                    Spacer()
                    Text(LocalizationManager.shared.isUsingAutomaticLanguage() ? NSLocalizedString("automatic", comment: "") : LocalizationManager.shared.getLanguageDisplayName(LocalizationManager.shared.getCurrentLanguage()))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)
                }
            }

            Toggle(isOn: Binding(
                get: { userSettings.smartTaskCreationEnabled },
                set: { userSettings.smartTaskCreationEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(NSLocalizedString("smart_task_creations", comment: "Smart Task Creation"))
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textPrimary)
                    Text(NSLocalizedString("smart_task_creation_description", comment: "Parse dates, priorities, hashtags from titles"))
                        .font(Theme.Typography.caption2())
                        .foregroundColor(palette.textSecondary)
                }
            }
            .tint(Theme.accent)

            // Only where the device can transcribe on device: elsewhere there is no mic to turn off.
            if VoiceAddRecorder.isSupported {
                Toggle(isOn: $voiceAddEnabled) {
                    VStack(alignment: .leading, spacing: Theme.spacing4) {
                        Text(NSLocalizedString("voice_add.setting_title", comment: "Voice add"))
                            .font(Theme.Typography.body())
                            .foregroundColor(palette.textPrimary)
                        Text(NSLocalizedString("voice_add.setting_description", comment: "Show a mic in quick add"))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(palette.textSecondary)
                    }
                }
                .tint(Theme.accent)
                .accessibilityIdentifier("settings.voiceAdd")
            }
        }
    }
}

/// Contacts section — only re-renders when ContactsService publishes
private struct SettingsContactsSection: View {
    @ThemedPalette private var palette
    @Environment(\.scenePhase) var scenePhase
    @ObservedObject private var contactsService = ContactsService.shared

    var body: some View {
        Section {
            if contactsService.authorizationStatus == .authorized || contactsService.authorizationStatus == .limited {
                HStack {
                    Label(NSLocalizedString("contacts.synced_contacts", comment: ""), systemImage: "person.crop.circle")
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    Text("\(contactsService.contactCount)")
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)
                }

                if let lastSync = contactsService.lastSyncDate {
                    HStack {
                        Label(NSLocalizedString("last_sync", comment: ""), systemImage: "clock")
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        Text(lastSync, style: .relative)
                            .font(Theme.Typography.caption1())
                            .foregroundColor(palette.textSecondary)
                    }
                }

                Button {
                    _Concurrency.Task { _ = try? await contactsService.syncContacts() }
                } label: {
                    HStack {
                        Label(NSLocalizedString("contacts.sync_contacts_now", comment: ""), systemImage: "arrow.triangle.2.circlepath")
                            .foregroundColor(Theme.accent)
                        Spacer()
                        if contactsService.isSyncing {
                            ProgressView().scaleEffect(0.8)
                        }
                    }
                }
                .disabled(contactsService.isSyncing)

                if contactsService.authorizationStatus == .limited {
                    Button { openContactsSettings() } label: {
                        HStack {
                            Label(NSLocalizedString("contacts.grant_full_access", comment: ""), systemImage: "person.crop.circle.badge.plus")
                                .foregroundColor(Theme.accent)
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(palette.textMuted)
                        }
                    }
                }
            } else if contactsService.authorizationStatus == .denied {
                Button { openContactsSettings() } label: {
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NSLocalizedString("contacts.access_required", comment: ""))
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                                Text(NSLocalizedString("contacts.open_settings_prompt", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "person.crop.circle.badge.exclamationmark")
                                .foregroundColor(.orange)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.textMuted)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Button { requestContactsAccess() } label: {
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(NSLocalizedString("contacts.add_collaborators", comment: ""))
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                                Text(NSLocalizedString("contacts.upload_for_collaboration", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .foregroundColor(Theme.accent)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.textMuted)
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            HStack(spacing: 4) {
                Image(systemName: "person.2.fill")
                Text(NSLocalizedString("contacts", comment: ""))
            }
        } footer: {
            Text(NSLocalizedString("contacts.footer_text", comment: ""))
                .font(Theme.Typography.caption2())
                .foregroundColor(palette.textSecondary)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                contactsService.checkAuthorizationStatus()
                if contactsService.hasPermission && contactsService.contactCount == 0 {
                    _Concurrency.Task {
                        await contactsService.fetchContactStatus()
                        if contactsService.contactCount == 0 {
                            _ = try? await contactsService.syncContacts()
                        }
                    }
                }
            }
        }
    }

    private func requestContactsAccess() {
        _Concurrency.Task {
            let granted = await contactsService.requestAccess()
            if granted { _ = try? await contactsService.syncContacts() }
        }
    }

    private func openContactsSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(AuthManager.shared)
}
