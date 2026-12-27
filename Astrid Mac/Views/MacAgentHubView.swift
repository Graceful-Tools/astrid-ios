//  MacAgentHubView.swift
//  Astrid for Mac — the Agent Hub (AITD-297), over the same `AgentHubModel` /
//  `WebhookSettingsModel` / `CustomAgentsModel` / `CopilotCloudAgentModel` as iOS. Replaces
//  MacAISettingsView + MacAIKeysView (Task f8687dfb): the agent rows (`AgentRowSection`,
//  shared with iOS since ADEV-1222), Custom Agents, the
//  assistant's model, and the GitHub App presented as server-run-only.
//  Since ADEV-442 it is Agents & Connections, as on web and iOS: each connection is drawn once,
//  on the agent row it works as or under one of the two sections below (core decides which).

#if os(macOS)
import AstridCore
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct MacAgentHubView: View {
    @StateObject private var model = AgentHubModel()
    @StateObject private var capabilities = ServerCapabilityService.shared
    @StateObject private var connections = ConnectionsModel()
    /// Connect / Manage on an agent row, or Add on a section (ADEV-467).
    @State private var flow: ConnectionFlow?
    @State private var showCustomAgents = false
    /// A Connections deep link asked for a sheet through this (AITD-458). The connections are on
    /// this screen now (ADEV-442), so the request only needs clearing.
    @AppStorage(MacSettingsTab.connectionsRequestKey) private var connectionsRequested = false

    var body: some View {
        let layout = connections.layout
        Form {
            if model.isLoading {
                Section { ProgressView().controlSize(.small) }
            } else if let loadErrorMessage = model.loadErrorMessage {
                Section {
                    HStack {
                        Text(loadErrorMessage).foregroundStyle(Theme.errorInk)
                        Spacer()
                        Button(NSLocalizedString("actions.retry", comment: "")) { _Concurrency.Task { await model.load() } }
                    }
                }
            } else {
                if let message = model.actionErrorMessage ?? model.setupErrorMessage {
                    Section { Text(message).macFont(.caption).foregroundStyle(Theme.errorInk) }
                }
                ForEach(model.rows) { row in
                    AgentRowSection(row: row, layout: layout, showsTitle: row.id == model.rows.first?.id,
                                    model: model, connections: connections) {
                        flow = .connectAgent(rowID: row.id)
                    }
                }

                if capabilities.capabilities.integrations.customAgents {
                    Section(NSLocalizedString("settings.agents.custom.title", comment: "")) {
                        HStack {
                            Text(NSLocalizedString("settings.agents.custom.subtitle", comment: ""))
                                .macFont(.caption).foregroundStyle(Theme.textMuted)
                            Spacer()
                            Button(NSLocalizedString("mac.manage", comment: "")) { showCustomAgents = true }
                        }
                        ConnectionRows(connections: layout.attached(to: CoreRules.customAgentsRowKey),
                                       model: connections)
                    }
                }
                MessagesRunnerSection(model: model)
                if !model.ownComputerAnswersMessages {
                    MacAssistantModelSection()
                }
                AgentConnectionsSections(layout: layout, model: connections) { inbound in
                    flow = .add(inbound: inbound)
                }

                GitHubConnectionSection()
            }
        }
        .formStyle(.grouped).macThemedSurface()
        .task { await model.load() }
        .task { await connections.load() }
        .connectionActions(connections, isActive: flow == nil)
        .sheet(item: $flow) { flow in
            ConnectionFlowSheet(flow: flow, hub: model, connections: connections)
        }
        .sheet(isPresented: $showCustomAgents) {
            MacAgentHubSheet(title: CustomAgentsScreen.title, height: 520) { CustomAgentsScreen() }
        }
        .onChange(of: connectionsRequested, initial: true) { _, requested in
            guard requested else { return }
            connectionsRequested = false
        }
        // OAuth completes in the browser; re-poll on focus so a new Copilot grant shows up.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !model.isLoading else { return }
            _Concurrency.Task { await model.refreshCopilotStatus() }
        }
    }
}

// MARK: - The assistant's model (server-run only)

struct MacAssistantModelSection: View {
    @State private var settings: AIAssistantSettings?
    @State private var agents: [AvailableAgent] = []
    @State private var loadFailed = false
    @State private var isSaving = false

    var body: some View {
        Section(String(format: NSLocalizedString("settings.agents.model.title", comment: ""), Brand.appName)) {
            Text(String(format: NSLocalizedString("settings.agents.model.description", comment: ""), Brand.appName))
                .macFont(.caption).foregroundStyle(Theme.textMuted)
            if let s = settings {
                if AvailableAgent.modelOptions(agents).isEmpty {
                    Text(String(format: NSLocalizedString("settings.agents.model.empty", comment: ""), Brand.appName, Brand.appName))
                        .macFont(.caption).foregroundStyle(Theme.warning)
                } else {
                    Picker(NSLocalizedString("settings.default_agent.title", comment: ""), selection: Binding(
                        get: { s.defaultAgentId ?? "" },
                        set: { newId in save(agentId: newId.isEmpty ? nil : newId) }
                    )) {
                        Text(NSLocalizedString("settings.default_agent.none", comment: "")).tag("")
                        ForEach(AvailableAgent.modelOptions(agents)) { a in
                            Text("\(a.name) · \(a.serviceDisplayName)").tag(a.id)
                        }
                    }
                }
                if isSaving { ProgressView().controlSize(.small) }
            } else if loadFailed {
                HStack {
                    Text(NSLocalizedString("mac.ai_settings_load_failed", comment: "")).foregroundStyle(Theme.errorInk)
                    Spacer()
                    Button(NSLocalizedString("actions.retry", comment: "")) { _Concurrency.Task { await load() } }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task { await load() }
    }

    private func load() async {
        loadFailed = false
        do {
            settings = try await ChatService.shared.getAIAssistantSettings()
            agents = (try? await ChatService.shared.fetchServerRunAgents()) ?? []
        } catch {
            loadFailed = true
        }
    }

    private func save(agentId: String?) {
        guard !isSaving else { return }
        isSaving = true
        _Concurrency.Task {
            defer { isSaving = false }
            if let updated = try? await ChatService.shared.updateAIAssistantSettings(defaultAgentId: agentId) {
                settings = updated
            }
        }
    }
}

// MARK: - One sheet chrome for every hub sub-screen (AITD-405)

/// The Mac presents the hub's sub-screens as sheets while iOS pushes them, so the Mac supplies a
/// header row, a `Done` button on ⏎ and a fixed size. That chrome used to be copy-pasted into each
/// of `MacWebhookSettingsView`, `MacCustomAgentsView` and `MacCopilotCloudAgentView`, which is what
/// made them twins of the iOS screens in the first place: the chrome was the only part that
/// differed, and it was written three times. Now it is written once, and the body inside it is the
/// shared screen from `Core/Platform/AgentHubScreens.swift`.
struct MacAgentHubSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    var height: CGFloat = 560
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).macFont(.headline)
                Spacer()
                Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }.keyboardShortcut(.return)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)
            content()
        }
        .frame(width: 520, height: height)
    }
}

#endif
