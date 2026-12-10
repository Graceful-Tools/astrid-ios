//  MacSettingsView.swift
//  Astrid for Mac — native Settings scene (⌘,) wired to the shared settings services (M1).
//
//  Reuses the shared, UserDefaults-first settings model (works offline; syncs when online).
//  Its panels are settings cards in web's readable column (ADEV-398, `MacSettingsPage.swift`).

#if os(macOS)
import SwiftUI

struct MacSettingsView: View {
    @StateObject private var capabilities = ServerCapabilityService.shared
    @StateObject private var featureFlags = FeatureFlagService.shared
    // Stored so a deep link can choose the tab before opening the window (AITD-452).
    @AppStorage(MacSettingsTab.defaultsKey) private var tab: MacSettingsTab = .general

    /// One size for every Mac settings surface (ADEV-398): this window opened at a fixed 500×380
    /// while List Settings and Edit Project sized themselves to the screen.
    static func size(screen: CGSize) -> CGSize { MacSettingsLayout.windowSize(screen: screen) }

    var body: some View {
        TabView(selection: $tab) {
            MacGeneralSettingsView()
                .tabItem { Label(NSLocalizedString("mac.general", comment: ""), systemImage: "gearshape") }
                .tag(MacSettingsTab.general)

            MacReminderSettingsView()
                .tabItem { Label(NSLocalizedString("reminders", comment: ""), systemImage: "bell") }
                .tag(MacSettingsTab.reminders)

            MacSyncSettingsView()
                .tabItem { Label(NSLocalizedString("sync", comment: ""), systemImage: "arrow.triangle.2.circlepath") }
                .tag(MacSettingsTab.sync)

            // Add and edit projects (ADEV-357), only where Project Mode is on.
            if ProjectsSettings.isShown(offered: MacProjectSelection.isOffered(
                deploymentShips: capabilities.capabilities.product.projectMode,
                flagEnabled: featureFlags.isEnabled(.projectMode))) {
                ProjectsSettingsView()
                    .macThemedSurface()
                    .tabItem { Label(NSLocalizedString("project_mode.projects_heading", comment: ""), systemImage: "rectangle.3.group") }
                    .tag(MacSettingsTab.projects)
            }

            MacAgentHubView()
                .tabItem { Label(AgentConnectionsCopy.title, systemImage: "sparkles") }
                .tag(MacSettingsTab.ai)

            MacLanguageSettingsView()
                .tabItem { Label(NSLocalizedString("language", comment: ""), systemImage: "globe") }
                .tag(MacSettingsTab.language)

            MacConnectionSettingsView()
                .tabItem { Label(NSLocalizedString("Connection", comment: ""), systemImage: "network") }
                .tag(MacSettingsTab.connection)

            MacAccountView()
                .tabItem { Label(NSLocalizedString("account", comment: ""), systemImage: "person.circle") }
                .tag(MacSettingsTab.account)
        }
        .frame(width: MacSettingsLayout.windowSize.width, height: MacSettingsLayout.windowSize.height)
    }
}

/// General: appearance and how tasks are entered and shown, as settings cards (ADEV-398).
struct MacGeneralSettingsView: View {
    @StateObject private var userSettings = UserSettingsService.shared
    @ObservedObject private var textSize = MacTextSize.shared
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    // Scroll bars are hidden by default (task 01d8cfa1); this puts them back for anyone who
    // wants the system behaviour.
    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    @AppStorage(VoiceAdd.enabledKey) private var voiceAddEnabled = true

    var body: some View {
        MacSettingsColumn {
            MacSettingsCard(systemImage: "paintbrush", title: NSLocalizedString("appearance", comment: "")) {
                Picker(NSLocalizedString("settings.appearance.theme", comment: ""), selection: $themeMode) {
                    ForEach(ThemeMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.inline)
                // The same setting as View ▸ Bigger / Smaller (⌘+ / ⌘−), AITD-469.
                Picker(NSLocalizedString("mac.text_size", comment: ""), selection: Binding(
                    get: { textSize.scale },
                    set: { textSize.set($0) }
                )) {
                    ForEach(MacTextSize.steps, id: \.self) { step in
                        Text(Double(step).formatted(.percent.precision(.fractionLength(0)))).tag(step)
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("settings.textSize")
                Toggle(NSLocalizedString("mac.show_scroll_bars", comment: ""), isOn: $showScrollBars)
            }
            MacSettingsCard(systemImage: "checklist", title: NSLocalizedString("tasks.tasks", comment: "")) {
                // Smart Task Creation — gates the shared SmartTaskParser in quick-add (a840511d).
                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    Toggle(NSLocalizedString("smart_task_creations", comment: ""), isOn: Binding(
                        get: { userSettings.smartTaskCreationEnabled },
                        set: { userSettings.smartTaskCreationEnabled = $0 }
                    ))
                    Text(NSLocalizedString("mac.smart_parse_hint", comment: ""))
                        .macFont(.caption).foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Voice add (ADEV-796): the device-local switch for the quick-add mic, shown only
                // where this Mac can transcribe on device — elsewhere there is no mic to turn off.
                if VoiceAddRecorder.isSupported {
                    VStack(alignment: .leading, spacing: Theme.spacing4) {
                        Toggle(NSLocalizedString("voice_add.setting_title", comment: ""), isOn: $voiceAddEnabled)
                            .accessibilityIdentifier("settings.voiceAdd")
                        Text(NSLocalizedString("voice_add.setting_description", comment: ""))
                            .macFont(.caption).foregroundStyle(Theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // Sub-tasks display (consumed by the list's subtask rendering, 3c945236).
                Picker(NSLocalizedString("mac.subtasks", comment: ""), selection: Binding(
                    get: { userSettings.settings.subtaskDisplay ?? "indented" },
                    set: { userSettings.updateSettings(UserSettings(subtaskDisplay: $0)) }
                )) {
                    Text(NSLocalizedString("settings.subtasks.indented", comment: "")).tag("indented")
                    Text(NSLocalizedString("settings.subtasks.under_parent", comment: "")).tag("under_parent")
                }
                .fixedSize()
            }
        }
    }
}

/// The Settings window's tabs, stored so a link can pick one (AITD-452).
enum MacSettingsTab: String {
    case general, reminders, sync, projects, ai, language, connection, account

    static let defaultsKey = "macSettingsTab"
    /// Set by a Connections link; the Agent Hub opens its Connections sheet and clears it (AITD-458).
    static let connectionsRequestKey = "macSettingsOpenConnections"

    /// The tab a web settings page lives on. Agents and Connections are one tab, Agents &
    /// Connections (MacAgentHubView, ADEV-442); pages the Mac has no screen for open General.
    init(page: SettingsPage) {
        switch page {
        case .agents, .chatgpt, .connections, .apiAccess: self = .ai
        case .reminders: self = .reminders
        case .account, .profile: self = .account
        case .language: self = .language
        case .appearance, .contacts, .debug, .about: self = .general
        }
    }

    /// Whether the page is the Connections sheet on the AI tab.
    static func opensConnections(_ page: SettingsPage) -> Bool {
        page == .connections || page == .apiAccess
    }
}
#endif
