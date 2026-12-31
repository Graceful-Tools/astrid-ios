//  MacAuthGateView.swift
//  Astrid for Mac — auth gate + native sign-in (tasks A1 + A2).
//
//  Root routing: restore the session on launch, then show the sign-in screen when signed out
//  and the shell when signed in — reacting live to AuthManager. Mirrors AstridApp.swift (iOS).
//  All auth logic is the shared AuthManager; this is presentation only.

#if os(macOS)
import SwiftUI
import AppKit
import UserNotifications

struct MacAuthGateView: View {
    @StateObject private var auth = AuthManager.shared
    @StateObject private var hotKeyController = QuickEntryHotKeyController()
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @AppStorage("mac.hasSeenOnboarding") private var hasSeenOnboarding = false
    @State private var showOnboarding = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if auth.isCheckingAuth {
                VStack(spacing: 12) {
                    if let character = Brand.characterImage {
                        Image(character).resizable().aspectRatio(contentMode: .fit)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    ProgressView().controlSize(.small)
                }
            } else if auth.isAuthenticated {
                MacRootView().listMoveConfirmation(.shared)
            } else {
                MacLoginView()
            }
        }
        .overlay { AppErrorBanner() }   // app-wide write-failure surface (Task 8a5f3066)
        .tint(Theme.accent)   // match the iOS app's accent blue app-wide
        .preferredColorScheme(themeMode.colorScheme)
        .animation(MacMotion.medium, value: themeMode)   // theme switch cross-fades (4c7b9f08)
        .task {
            // Under XCTest, keep the host inert: these long-lived loops (sync/hotkey)
            // otherwise prevent a clean process exit and make teardown hang (Task 90fa7975).
            guard !MacRuntime.isRunningTests else { return }
            switch MacUITestArgs.launchAuth {
            case .normal:
                break
            case .signedOut:
                // UI testing with no session: a clean signed-out state with no network work, so
                // the sign-in screen shows deterministically regardless of the machine's saved
                // session (6c30df95).
                auth.isCheckingAuth = false
                auth.isAuthenticated = false
                return
            case .injectedSession:
                // UI testing with the per-run account (AITD-529): sign in with it — the keychain
                // returns only the injected cookie under the flag — and start nothing else. No
                // Services entry, notification prompt or global hotkey: a modal prompt swallows
                // every click beneath it (task b86c97c5).
                await auth.checkAuthentication()
                if auth.isAuthenticated { await startSession() }
                return
            }
            MacServiceProvider.register()          // Services menu "Add to Astrid" (Task 3b9883d0)

            // Local reminder notifications on Mac (Task 8b81fb9e): register + request permission,
            // then schedule for current tasks. Works offline too (local tasks have due dates).
            MacWakeRecovery.start()   // live updates must survive sleep (task de2764fb)
            UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
            NotificationManager.shared.registerNotificationCategories()
            _ = try? await NotificationManager.shared.requestPermission()

            await auth.checkAuthentication()
            hotKeyController.registerIfNeeded()
            if auth.isAuthenticated { await startSession() }
            await NotificationManager.shared.rescheduleAllNotifications(for: TaskService.shared.tasks)
        }
        .onChange(of: auth.isAuthenticated) { _, isAuth in
            _Concurrency.Task {
                if isAuth { await startSession() }
                else {
                    // Re-arm, or signing back in inside this process starts nothing. The core drops
                    // its live stream itself on sign-out.
                    MacSessionStart.release()
                }
            }
        }
        // Global Quick Add hotkey (and menu-bar/command actions) post this; open + focus the
        // Quick Add window here where openWindow is available (Task e51bec20).
        .onReceive(NotificationCenter.default.publisher(for: .astridOpenQuickAdd)) { _ in
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: QuickEntryHotKeyController.windowID)
        }
        // Route astrid:// / https://astrid.cc task, list and settings deep links (Tasks 84993a68, AITD-452).
        .onOpenURL { url in
            if let link = MacDeepLink.parse(url) {
                MacDeepLinkRouter.route(link, openSettings: openSettings)
            }
        }
        .onChange(of: auth.isCheckingAuth) { _, checking in
            // Show onboarding once, after the initial auth check resolves (Task 0eeac7e8).
            // Skipped under UI testing (-uiTesting) for a deterministic login screen.
            let uiTesting = MacUITestArgs.isUITesting
            if !checking && !hasSeenOnboarding && !MacRuntime.isRunningTests && !uiTesting { showOnboarding = true }
        }
        .sheet(isPresented: $showOnboarding, onDismiss: { hasSeenOnboarding = true }) {
            MacOnboardingView()
        }
    }

    /// Post-auth service startup — mirrors AstridApp.swift (live updates + sync workers).
    private func startSession() async {
        // Local-only mode has no server session — skip network services.
        //
        // This guard comes FIRST so local-only mode does not consume the launch latch below:
        // nothing has started, so nothing should be marked as started, and switching to an online
        // mode later must still be able to bring the session up.
        guard ConnectionModeManager.shared.currentMode != .offlineOnly else { return }

        // AITD-315: cold launch reaches this down two paths — `checkAuthentication()` flipping
        // `isAuthenticated` fires `.onChange`, and the enclosing `.task` then calls it again on the
        // next line. Both used to run, so every launch with a stored session pulled all lists and
        // all tasks twice and hit GitHub twice. Whoever gets here first owns the startup.
        guard MacSessionStart.claim() else { return }
        AppCore.shared.networkRestored()                 // queued writes and live updates, now

        // Full task+list sync via the SHARED SyncManager (same path as iOS): fetches every list
        // and every task (paginated) into the global stores; astrid-core keeps them fresh after.
        // This is why lists / My Tasks now show everything instead of only opened lists.
        try? await SyncManager.shared.performFullSync(includeUserTasks: true)

        // Honor remote feature rollouts before scheduling gated providers (Task b0048881).
        await FeatureFlagService.shared.refreshIfStale()

        await GitHubSyncService.shared.refreshStatus()
        GitHubSyncService.shared.scheduleSync()

        // Google Tasks is behind a remote rollout / kill switch — only touch it when enabled.
        // (The service self-gates too, but skip the work entirely when off.)
        if FeatureFlagService.shared.isEnabled(.googleTasks) {
            await GoogleTasksSyncService.shared.refreshStatus()
            GoogleTasksSyncService.shared.scheduleSync()
        }

        // Pushes and reminder emails in the app's language (AITD-663); a no-op unless it changed.
        await ServerLocaleSync.shared.syncIfNeeded()
    }
}

/// Native sign-in screen — Passkey-first (primary), with Google/Apple. Passkeys share the
/// astrid.cc Relying Party with web + iOS (webcredentials associated-domain + AASA). All via
/// the shared AuthManager; mirrors the iOS LoginView, adapted to native macOS (ASAuthorization).
struct MacLoginView: View {
    @StateObject private var auth = AuthManager.shared
    /// The connected deployment's brand. Starts as this build's own values, so the
    /// lockup below is never blank and never flashes a placeholder (task 97208a72).
    @ObservedObject private var serverCapabilities = ServerCapabilityService.shared
    @State private var showSignUp = false
    @State private var email = ""
    /// A local-only passkey request found nothing on this Mac: offer the routes explicitly
    /// instead of greeting the user with the nearby-device QR (AITD-298).
    @State private var showPasskeyAlternatives = false
    /// "Use a different server" (ADEV-118).
    @State private var showServerPicker = false
    @StateObject private var serverPicker = ServerPickerModel()
    private var serverSwitcher: ServerSwitcher { .shared }

    /// Only the methods the connected deployment supports, and Apple only when this build is
    /// entitled to it (SignInMethods).
    private var signInMethods: SignInMethods {
        .offered(by: serverCapabilities.capabilities.auth, appleEntitled: MacSignInOptions.showsAppleSignIn)
    }

    /// Native buttons on the build's own server, the server's page on anyone else's (ADEV-119).
    private var signInPlan: SignInPlan {
        .forServer(isCustom: serverSwitcher.isCustom, host: serverSwitcher.currentHost,
                   auth: serverCapabilities.capabilities.auth, appleEntitled: MacSignInOptions.showsAppleSignIn)
    }

    private var emailValid: Bool { EmailAddress.isPlausible(email) }

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                if let character = Brand.characterImage {
                    Image(character).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                VStack(spacing: 2) {
                    Text(serverCapabilities.capabilities.brand.resolvedWordmark)
                        .macFont(.system(size: 34, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    Text(serverCapabilities.capabilities.brand.resolvedSlogan)
                        .macFont(.system(size: 16)).foregroundStyle(Theme.textSecondary)
                }
                Text(NSLocalizedString("auth.sign_in_header", comment: "")).macFont(.headline).foregroundStyle(Theme.textPrimary)
            }
            .padding(.bottom, 4)

            VStack(spacing: 10) {
                // In the order the deployment lists them (AITD-465). Apple only shows when this
                // build is entitled too: the Developer ID profile cannot carry Sign In with Apple
                // (MacSignInOptions, folded into SignInMethods).
                switch signInPlan {
                case .native(let methods):
                    ForEach(methods.buttons) { provider in
                        signInButton(for: provider)
                    }
                case .serverPage(let host) where serverCapabilities.chosenServerTooOld:
                    // Too old for this app: say so rather than start a sign-in that cannot
                    // finish (ADEV-121).
                    Text(ServerCompatibility.message(host: host))
                        .macFont(.callout).foregroundStyle(Theme.errorInk)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("login.serverTooOld")
                case .serverPage(let host):
                    // A partner's server: its own sign-in page (ADEV-119).
                    Button { run { try await auth.signInWithBrowser(provider: nil) } } label: {
                        Label(String(format: NSLocalizedString("auth.sign_in_on_server", comment: ""), host),
                              systemImage: "globe")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(auth.isLoading)
                    .accessibilityIdentifier("login.serverPage")
                }
            }
            .frame(width: 280)

            VStack(spacing: 6) {
                if !serverSwitcher.isCustom {
                    // In-app passkey sign-up is bound to this build's own domain (ADEV-119).
                    Button(NSLocalizedString("mac.new_here", comment: "")) { showSignUp = true }
                        .buttonStyle(.link).macFont(.callout)
                }
                Button(NSLocalizedString("mac.continue_without_account", comment: "")) {
                    _Concurrency.Task { await ConnectionModeManager.shared.createLocalUser() }
                }
                .buttonStyle(.link).macFont(.callout).foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("login.offline")
                serverFooter
            }

            if auth.isLoading { ProgressView().controlSize(.small) }
            if let err = auth.errorMessage, !err.isEmpty {
                Text(err).macFont(.caption).foregroundStyle(Theme.errorInk)
                    .multilineTextAlignment(.center).frame(width: 300)
            }
        }
        .padding(40)
        .frame(width: 400)
        .background(Theme.bgPrimary)
        .sheet(isPresented: $showSignUp) { signUpSheet }
        .sheet(isPresented: $showServerPicker) { serverPickerSheet }
        // Ask the connected deployment who it is. /api/v1/capabilities is
        // unauthenticated precisely so this can happen before sign-in — which is exactly
        // when the app needs to know which brand to show. Failure leaves this build's
        // own brand in place (task 97208a72).
        .task { await serverCapabilities.refreshIfServerChanged() }
    }

    /// Which server this screen signs in to, and the way to another (ADEV-118).
    @ViewBuilder
    private var serverFooter: some View {
        if serverSwitcher.isCustom {
            Text(String(format: NSLocalizedString("server.current", comment: ""), serverSwitcher.currentHost))
                .macFont(.caption).foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("login.server")
        }
        // Device management can fix the server; then there is no way to change it (ADEV-122).
        if !serverSwitcher.isLocked {
            if serverSwitcher.isCustom {
                Button(String(format: NSLocalizedString("server.use_brand", comment: ""), Brand.appName)) {
                    _Concurrency.Task { await serverSwitcher.use(nil) }
                }
                .buttonStyle(.link).macFont(.callout)
            }
            Button(NSLocalizedString("server.use_different", comment: "")) {
                serverPicker.address = ""
                showServerPicker = true
            }
            .buttonStyle(.link).macFont(.callout).foregroundStyle(Theme.textSecondary)
            .accessibilityIdentifier("login.useDifferentServer")
        }
    }

    private var serverPickerSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(NSLocalizedString("server.picker_title", comment: "")).macFont(.headline).foregroundStyle(Theme.textPrimary)
            Text(NSLocalizedString("server.picker_message", comment: ""))
                .macFont(.callout).foregroundStyle(Theme.textSecondary)
            TextField(NSLocalizedString("server.address_placeholder", comment: ""), text: $serverPicker.address)
                .textFieldStyle(.roundedBorder).onSubmit(connectServer)
                .accessibilityIdentifier("server.address")
            if let error = serverPicker.errorMessage {
                Text(error).macFont(.caption).foregroundStyle(Theme.errorInk)
                    .accessibilityIdentifier("server.error")
            }
            HStack {
                if serverPicker.isChecking { ProgressView().controlSize(.small) }
                Spacer()
                Button(NSLocalizedString("actions.cancel", comment: "")) { showServerPicker = false }
                    .keyboardShortcut(.escape, modifiers: [])
                Button(NSLocalizedString("server.connect", comment: ""), action: connectServer)
                    .buttonStyle(.borderedProminent).disabled(!serverPicker.canConnect)
                    .accessibilityIdentifier("server.connect")
            }
        }
        .padding(Theme.spacing20)
        .frame(width: 380)
        .background(Theme.bgPrimary)
    }

    private func connectServer() {
        _Concurrency.Task {
            if await serverPicker.connect() { showServerPicker = false }
        }
    }

    private var signUpSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(NSLocalizedString("auth.create_account", comment: "")).macFont(.headline).foregroundStyle(Theme.textPrimary)
            Text(NSLocalizedString("mac.passkey_intro", comment: ""))
                .macFont(.callout).foregroundStyle(Theme.textSecondary)
            TextField(NSLocalizedString("auth.email", comment: ""), text: $email).textFieldStyle(.roundedBorder).onSubmit(signUp)
            HStack {
                Spacer()
                Button(NSLocalizedString("actions.cancel", comment: "")) { showSignUp = false }.keyboardShortcut(.escape, modifiers: [])
                Button(NSLocalizedString("mac.create_passkey", comment: ""), action: signUp)
                    .buttonStyle(.borderedProminent).disabled(!emailValid)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(Theme.bgPrimary)
    }

    @ViewBuilder
    private func signInButton(for provider: SignInProvider) -> some View {
        switch provider {
        case .passkey:
            // Passkey — the primary sign-in (discoverable credential; no email needed). Local
            // credentials first: iCloud Keychain and enabled password managers, never the
            // nearby-device QR as the opening move (AITD-298).
            Button { signInWithPasskey(PasskeySignInPlan.initialPresentation(isMac: true)) } label: {
                Label(NSLocalizedString("mac.sign_in_passkey", comment: ""), systemImage: "person.badge.key.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(auth.isLoading)
            .accessibilityIdentifier("login.passkey")

            if showPasskeyAlternatives {
                passkeyAlternatives
            }
        case .google:
            secondaryButton(NSLocalizedString("auth.continue_with_google", comment: ""), "globe") { try await auth.signInWithGoogle() }
        case .apple:
            secondaryButton(NSLocalizedString("mac.sign_in_apple", comment: ""), "apple.logo") { try await auth.signInWithApple() }
        case .github:
            secondaryButton(NSLocalizedString("auth.continue_with_github", comment: ""), "chevron.left.forwardslash.chevron.right") {
                try await auth.signInWithBrowser(provider: .github)
            }
        case .sso:
            secondaryButton(NSLocalizedString("auth.continue_with_sso", comment: ""), "building.2") {
                try await auth.signInWithBrowser(provider: .sso)
            }
        }
    }

    private func secondaryButton(_ title: String, _ icon: String, _ op: @escaping () async throws -> Void) -> some View {
        Button { run(op) } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).controlSize(.large).disabled(auth.isLoading)
    }

    private func signUp() {
        guard emailValid else { return }
        showSignUp = false
        run { try await auth.signUpWithPasskey(email: EmailAddress.trimmed(email)) }
    }

    private func run(_ op: @escaping () async throws -> Void) {
        _Concurrency.Task { try? await op() }
    }

    // MARK: - Passkey (AITD-298)

    /// The routes offered when nothing on this Mac answered: a passkey on another device (the
    /// full system sheet — the QR, when asked for), or a password manager enabled as a provider.
    private var passkeyAlternatives: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(NSLocalizedString("mac.passkey_no_local", comment: ""))
                .macFont(.callout).foregroundStyle(Theme.textPrimary)
            Button {
                signInWithPasskey(PasskeySignInPlan.otherDevicePresentation)
            } label: {
                Label(NSLocalizedString("mac.passkey_use_other_device", comment: ""), systemImage: "qrcode")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered).disabled(auth.isLoading)
            .accessibilityIdentifier("login.passkey.otherDevice")
            Button {
                PlatformApplication.open(PasskeySignInPlan.passwordOptionsSettingsURL)
            } label: {
                Label(NSLocalizedString("mac.passkey_password_manager", comment: ""), systemImage: "key.horizontal")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("login.passkey.passwordManager")
            Text(NSLocalizedString("mac.passkey_password_manager_hint", comment: ""))
                .macFont(.caption).foregroundStyle(Theme.textSecondary)
        }
        .padding(12)
        .background(Theme.bgSecondary, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("login.passkey.alternatives")
    }

    private func signInWithPasskey(_ presentation: PasskeyPresentation) {
        _Concurrency.Task {
            do {
                try await auth.signInWithPasskey(email: nil, presentation: presentation)
                showPasskeyAlternatives = false
            } catch let error as PasskeyError {
                switch PasskeySignInPlan.nextStep(after: presentation, error: error) {
                case .offerAlternatives: showPasskeyAlternatives = true
                case .surfaceError, .none: break   // AuthManager already set errorMessage for real failures
                }
            } catch {
                // Non-passkey failures (network, server) are surfaced by AuthManager.errorMessage.
            }
        }
    }
}
#endif
