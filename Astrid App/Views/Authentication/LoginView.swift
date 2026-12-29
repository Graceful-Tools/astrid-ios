import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @EnvironmentObject var authManager: AuthManager
    @ObservedObject private var connectionManager = ConnectionModeManager.shared
    /// The connected deployment's brand. Starts as this build's own values, so the
    /// lockup below is never blank and never flashes a placeholder (task 97208a72).
    @ObservedObject private var serverCapabilities = ServerCapabilityService.shared
    @Environment(\.colorScheme) var colorScheme
    @ThemedPalette private var palette

    @State private var isLoading = false
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var showPasskeyEmailSheet = false
    @State private var passkeyEmail = ""
    @State private var isCreatingLocalUser = false
    @State private var showServerPicker = false
    /// Read when the screen draws; a switch re-renders it through `serverCapabilities`.
    private var serverSwitcher: ServerSwitcher { .shared }

    /// Only the methods the connected deployment supports — a partner without Google or
    /// Apple sign-in must not show buttons that fail on tap (SignInMethods).
    private var signInMethods: SignInMethods { .offered(by: serverCapabilities.capabilities.auth) }

    /// Native buttons on the build's own server, the server's page on anyone else's (ADEV-119).
    private var signInPlan: SignInPlan {
        .forServer(isCustom: serverSwitcher.isCustom, host: serverSwitcher.currentHost,
                   auth: serverCapabilities.capabilities.auth)
    }

    #if DEBUG
    @State private var showingServerSettings = false
    #endif

    var body: some View {
        NavigationStack {
            ZStack {
                // Background matching web app theme
                (palette.bgPrimary)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: Theme.spacing16) {
                        Spacer()
                            .frame(height: Theme.spacing16)

                        // Logo and Title - centered layout with larger icon
                        HStack(spacing: Theme.spacing16) {
                            // Astrid character icon on left (2x bigger)
                            if let character = Brand.characterImage {
                                Image(character)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 88, height: 88)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                            }

                            // Logo text and tagline on right
                            VStack(alignment: .leading, spacing: 4) {
                                Text(serverCapabilities.capabilities.brand.resolvedWordmark)
                                    .font(.system(size: 34, weight: .bold))
                                    .foregroundColor(palette.textPrimary)

                                Text(serverCapabilities.capabilities.brand.resolvedSlogan)
                                    .font(.system(size: 16))
                                    .foregroundColor(palette.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity)  // Center the entire unit

                        Spacer()
                            .frame(height: Theme.spacing12)

                        // Sign in header and error display
                        VStack(spacing: Theme.spacing16) {
                            Text(NSLocalizedString("auth.sign_in_header", comment: ""))
                                .font(Theme.Typography.headline())
                                .foregroundColor(palette.textPrimary)

                            if showError {
                                HStack(spacing: Theme.spacing8) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .font(Theme.Typography.caption1())
                                    Text(errorMessage)
                                        .font(Theme.Typography.caption1())
                                }
                                .foregroundColor(palette.errorInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Theme.spacing4)
                            }
                        }
                        .padding(.horizontal, Theme.spacing32)

                        // Sign-in buttons, in the order the deployment lists them (AITD-465)
                        VStack(spacing: Theme.spacing12) {
                            switch signInPlan {
                            case .native(let methods):
                                ForEach(methods.buttons) { provider in
                                    signInButton(for: provider)
                                }
                            case .serverPage(let host) where serverCapabilities.chosenServerTooOld:
                                // Too old for this app: say so rather than start a sign-in that
                                // cannot finish (ADEV-121).
                                Text(ServerCompatibility.message(host: host))
                                    .font(Theme.Typography.caption1())
                                    .foregroundColor(palette.errorInk)
                                    .multilineTextAlignment(.center)
                                    .accessibilityIdentifier("login.serverTooOld")
                            case .serverPage(let host):
                                // A partner's server: its own sign-in page (ADEV-119).
                                providerButton(icon: "globe",
                                               title: String(format: NSLocalizedString("auth.sign_in_on_server", comment: ""), host),
                                               background: palette.bgTertiary, foreground: palette.textPrimary) {
                                    _Concurrency.Task { await signInWithBrowser(nil) }
                                }
                                .accessibilityIdentifier("login.serverPage")
                            }

                            // Divider
                            HStack {
                                Rectangle()
                                    .fill(palette.inputBorder)
                                    .frame(height: 1)
                                Text(NSLocalizedString("auth.or", comment: "or"))
                                    .font(Theme.Typography.caption1())
                                    .foregroundColor(palette.textSecondary)
                                    .padding(.horizontal, Theme.spacing8)
                                Rectangle()
                                    .fill(palette.inputBorder)
                                    .frame(height: 1)
                            }
                            .padding(.vertical, Theme.spacing8)

                            // 4. Use without account button
                            Button {
                                createLocalUser()
                            } label: {
                                HStack(spacing: Theme.spacing12) {
                                    if isCreatingLocalUser {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle(tint: palette.textPrimary))
                                    } else {
                                        Image(systemName: "iphone")
                                            .font(Theme.Typography.headline())
                                    }
                                    Text(NSLocalizedString("auth.use_without_account", comment: "Use without account"))
                                        .font(Theme.Typography.headline())
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                            }
                            .buttonStyle(.plain)
                            .background(palette.bgTertiary)
                            .foregroundColor(palette.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLarge))
                            .disabled(isLoading || isCreatingLocalUser)
                            .opacity(isLoading || isCreatingLocalUser ? 0.6 : 1.0)
                            // The same identifier as WelcomeChoiceView's button: signing out lands
                            // HERE, and the UI suite finds "signed out" by it (AITD-526).
                            .accessibilityIdentifier("login.useWithoutAccount")

                            // Description text
                            Text(NSLocalizedString("auth.local_mode_description", comment: "Your tasks stay on this device. Sign in later to sync across devices."))
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, Theme.spacing4)

                            serverFooter
                        }
                        .padding(.horizontal, Theme.spacing32)

                        Spacer()
                            .frame(height: Theme.spacing24)
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
            }
            #if DEBUG
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingServerSettings = true
                    } label: {
                        Image(systemName: "server.rack")
                            .foregroundColor(palette.textMuted)
                    }
                }
            }
            .sheet(isPresented: $showingServerSettings) {
                NavigationStack {
                    ServerSettingsView()
                }
            }
            #else
            .navigationBarHidden(true)
            #endif
            .sheet(isPresented: $showServerPicker) {
                ServerPickerSheet { showServerPicker = false }
                    .keyboardAwareModal(detents: [.medium], fitsContent: true)
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showPasskeyEmailSheet) {
                PasskeyEmailSheet(
                    email: $passkeyEmail,
                    isLoading: $isLoading,
                    onCancel: {
                        showPasskeyEmailSheet = false
                    },
                    onCreate: {
                        showPasskeyEmailSheet = false
                        _Concurrency.Task { await signUpWithPasskey() }
                    },
                    onSignIn: {
                        showPasskeyEmailSheet = false
                        _Concurrency.Task { await signInWithPasskey() }
                    }
                )
                .keyboardAwareModal(detents: [.height(380)], fitsContent: true)
                .presentationDragIndicator(.visible)
            }
            // Ask the connected deployment who it is. /api/v1/capabilities is
            // unauthenticated precisely so this can happen before sign-in — which is
            // exactly when the app needs to know which brand and which sign-in methods
            // to show. Failure leaves this build's own brand in place (task 97208a72).
            .task { await serverCapabilities.refreshIfServerChanged() }
        }
    }

    /// Which server this screen signs in to, and the way to another (ADEV-118).
    @ViewBuilder
    private var serverFooter: some View {
        VStack(spacing: Theme.spacing4) {
            if serverSwitcher.isCustom {
                Text(String(format: NSLocalizedString("server.current", comment: ""), serverSwitcher.currentHost))
                    .font(Theme.Typography.caption2())
                    .foregroundColor(palette.textSecondary)
                    .accessibilityIdentifier("login.server")
            }
            // Device management can fix the server; then there is no way to change it (ADEV-122).
            if !serverSwitcher.isLocked {
                if serverSwitcher.isCustom {
                    Button(String(format: NSLocalizedString("server.use_brand", comment: ""), Brand.appName)) {
                        _Concurrency.Task { await serverSwitcher.use(nil) }
                    }
                    .font(Theme.Typography.caption1())
                }
                Button(NSLocalizedString("server.use_different", comment: "")) {
                    showServerPicker = true
                }
                .font(Theme.Typography.caption1())
                .accessibilityIdentifier("login.useDifferentServer")
            }
        }
        .padding(.top, Theme.spacing8)
    }

    @ViewBuilder
    private func signInButton(for provider: SignInProvider) -> some View {
        let neutralBackground = palette.bgTertiary
        let neutralForeground = palette.textPrimary
        switch provider {
        case .google:
            providerButton(icon: "globe", titleKey: "auth.continue_with_google",
                           background: Theme.accent, foreground: .white) {
                _Concurrency.Task { await signInWithGoogle() }
            }
        case .passkey:
            // Opens the dialog with New/Returning options
            providerButton(icon: "person.badge.key.fill", titleKey: "auth.continue_with_passkey",
                           background: neutralBackground, foreground: neutralForeground) {
                passkeyEmail = ""
                showPasskeyEmailSheet = true
            }
        case .apple:
            providerButton(icon: "apple.logo", titleKey: "auth.continue_with_apple",
                           background: .black, foreground: .white) {
                _Concurrency.Task { await signInWithApple() }
            }
        case .github:
            providerButton(icon: "chevron.left.forwardslash.chevron.right", titleKey: "auth.continue_with_github",
                           background: neutralBackground, foreground: neutralForeground) {
                _Concurrency.Task { await signInWithBrowser(.github) }
            }
        case .sso:
            providerButton(icon: "building.2", titleKey: "auth.continue_with_sso",
                           background: neutralBackground, foreground: neutralForeground) {
                _Concurrency.Task { await signInWithBrowser(.sso) }
            }
        }
    }

    private func providerButton(icon: String, titleKey: String, background: Color, foreground: Color,
                                action: @escaping () -> Void) -> some View {
        providerButton(icon: icon, title: NSLocalizedString(titleKey, comment: ""),
                       background: background, foreground: foreground, action: action)
    }

    private func providerButton(icon: String, title: String, background: Color, foreground: Color,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing12) {
                Image(systemName: icon)
                    .font(Theme.Typography.headline())
                Text(title)
                    .font(Theme.Typography.headline())
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
        }
        .buttonStyle(.plain)
        .background(background)
        .foregroundColor(foreground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLarge))
        .disabled(isLoading)
        .opacity(isLoading ? 0.6 : 1.0)
    }

    private func signInWithBrowser(_ provider: SignInProvider?) async {
        isLoading = true
        showError = false

        do {
            try await authManager.signInWithBrowser(provider: provider)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        }
    }

    private func signInWithApple() async {
        isLoading = true
        showError = false

        do {
            try await authManager.signInWithApple()
        } catch {
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        }
    }

    private func signInWithGoogle() async {
        isLoading = true
        showError = false

        do {
            try await authManager.signInWithGoogle()
        } catch {
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        }
    }

    private func signInWithPasskey() async {
        isLoading = true
        showError = false

        do {
            try await authManager.signInWithPasskey()
        } catch let error as PasskeyError {
            // Don't show error for user cancellation
            if case .userCancelled = error {
                isLoading = false
                return
            }
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        }
    }

    private func signUpWithPasskey() async {
        isLoading = true
        showError = false

        do {
            try await authManager.signUpWithPasskey(email: EmailAddress.trimmed(passkeyEmail))
        } catch let error as PasskeyError {
            // Don't show error for user cancellation
            if case .userCancelled = error {
                isLoading = false
                return
            }
            // Handle existing user - suggest sign in instead
            if case .existingUser = error {
                errorMessage = error.localizedDescription
                showError = true
                isLoading = false
                return
            }
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            showError = true
            isLoading = false
        }
    }

    private func createLocalUser() {
        isCreatingLocalUser = true
        showError = false

        _Concurrency.Task {
            await connectionManager.createLocalUser()
            isCreatingLocalUser = false
        }
    }
}

// MARK: - Passkey Email Sheet

struct PasskeyEmailSheet: View {
    @Binding var email: String
    @Binding var isLoading: Bool
    let onCancel: () -> Void
    let onCreate: () -> Void
    let onSignIn: () -> Void  // For returning users without email
    @Environment(\.colorScheme) var colorScheme
    @ThemedPalette private var palette
    @FocusState private var isEmailFocused: Bool

    private var hasValidEmail: Bool { EmailAddress.isPlausible(email) }

    var body: some View {
        VStack(spacing: Theme.spacing20) {
            // Header
            VStack(spacing: Theme.spacing8) {
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 32))
                    .foregroundColor(Theme.accent)

                Text(NSLocalizedString("auth.continue_passkey", comment: "Continue with Passkey"))
                    .font(Theme.Typography.headline())
                    .foregroundColor(palette.textPrimary)
            }
            .padding(.top, Theme.spacing16)

            // New user - Email input
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Text(NSLocalizedString("auth.new_user", comment: "New?"))
                    .font(Theme.Typography.body())
                    .foregroundColor(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.spacing24)

                TextField("Enter your email", text: $email)
                    .font(Theme.Typography.body())
                    .padding(Theme.spacing12)
                    .background(palette.inputBg)
                    .foregroundColor(palette.textPrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radiusMedium)
                            .stroke(palette.inputBorder, lineWidth: 1)
                    )
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .autocapitalization(.none)
                    .focused($isEmailFocused)
                    .disabled(isLoading)
                    .padding(.horizontal, Theme.spacing24)
            }

            // Returning user - Only show when no email entered
            if email.isEmpty {
                Text(NSLocalizedString("auth.returning_user", comment: "Returning?"))
                    .font(Theme.Typography.body())
                    .foregroundColor(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.spacing24)
            }

            // Single button that handles both cases
            Button {
                if hasValidEmail {
                    onCreate()  // New user with email
                } else {
                    onSignIn()  // Returning user - authenticate
                }
            } label: {
                HStack(spacing: Theme.spacing8) {
                    if isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(palette.textPrimary)
                    } else {
                        Image(systemName: "person.badge.key.fill")
                    }
                    Text(NSLocalizedString("auth.continue_passkey", comment: "Continue with Passkey"))
                        .font(Theme.Typography.headline())
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
            }
            .buttonStyle(.plain)
            .background(palette.bgTertiary)
            .foregroundColor(palette.textPrimary)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLarge))
            .disabled(isLoading)
            .padding(.horizontal, Theme.spacing24)

            // Cancel button
            Button("Back") {
                onCancel()
            }
            .font(Theme.Typography.body())
            .foregroundColor(palette.textSecondary)

            Spacer()
        }
        .background(palette.bgPrimary)
    }
}

#Preview {
    LoginView()
        .environmentObject(AuthManager.shared)
}
