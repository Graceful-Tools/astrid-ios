//  AgentHubView.swift
//  The iOS Agents & Connections screen (AITD-297; one screen since ADEV-442) — native equivalent
//  of astrid-web's Agents & Connections page. Each connection is drawn once: on the agent row it
//  works as, under "Can access Astrid", or under "Astrid can access" (core decides which), and
//  each agent says Connected or Not connected by core's rule.
//
//  Per provider row the first question is who owns the runtime; the transport appears only
//  under "I run it". State and every rule live in `AgentHubModel` (shared with Mac); this file
//  is layout plus the two iOS-only mechanics: the in-app OAuth sheet and the pasteboard.

import AstridCore
import SwiftUI

struct AgentHubView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AgentHubModel()
    @StateObject private var capabilities = ServerCapabilityService.shared
    @StateObject private var connections = ConnectionsModel()
    /// Connect / Manage on an agent row, or Add on a section (ADEV-467).
    @State private var flow: ConnectionFlow?

    @State private var keyInputs: [String: String] = [:]
    @State private var editingKeyServices: Set<String> = []
    @State private var showCustomAgents = false

    private var origin: String { Constants.API.baseURL }

    var body: some View {
        let layout = connections.layout
        Form {
            introSection

            if model.isLoading {
                Section {
                    HStack {
                        ProgressView()
                        Text(NSLocalizedString("settings.agents.loading", comment: ""))
                    }
                }
            } else if let loadErrorMessage = model.loadErrorMessage {
                Section {
                    VStack(alignment: .leading, spacing: Theme.spacing8) {
                        Label(loadErrorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Button(NSLocalizedString("actions.retry", comment: "")) {
                            _Concurrency.Task { await model.load() }
                        }
                    }
                }
            } else {
                if let actionErrorMessage = model.actionErrorMessage {
                    Section {
                        Label(actionErrorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(Theme.Typography.caption1())
                            .foregroundStyle(.red)
                    }
                }
                if let setupErrorMessage = model.setupErrorMessage {
                    Section {
                        Label(setupErrorMessage, systemImage: "exclamationmark.triangle")
                            .font(Theme.Typography.caption1())
                            .foregroundStyle(.orange)
                    }
                }

                ForEach(model.rows) { row in
                    agentSection(row, layout: layout)
                }

                if capabilities.capabilities.integrations.customAgents {
                    customAgentsSection(layout: layout)
                }

                AgentConnectionsSections(layout: layout, model: connections) { inbound in
                    flow = .add(inbound: inbound)
                }
                assistantModelSection
                githubSection
            }
        }
        .scrollContentBackground(.hidden)
        .themedBackgroundPrimary()
        .navigationTitle(AgentConnectionsCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showCustomAgents) { CustomAgentsScreen() }
        .task { await model.load() }
        .task { await connections.load() }
        .refreshable {
            async let agents: Void = model.load()
            async let list: Void = connections.load()
            _ = await (agents, list)
        }
        .connectionActions(connections)
        .sheet(item: $flow) { flow in
            ConnectionFlowSheet(flow: flow, hub: model, connections: connections)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !model.isLoading else { return }
            _Concurrency.Task { await model.refreshCopilotStatus() }
        }
    }

    // MARK: - Sections

    private var introSection: some View {
        Section {
            Text(String(format: NSLocalizedString("settings.agents.description", comment: ""), Brand.appName))
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
            if capabilities.capabilities.integrations.mcp, let guide = AgentHubLinks.loopsGuide(origin: origin) {
                Button {
                    openURL(guide)
                } label: {
                    Label(NSLocalizedString("settings.agents.guide_link", comment: ""), systemImage: "book")
                }
                if let download = AgentHubLinks.workflowDownload(origin: origin) {
                    Button {
                        openURL(download)
                    } label: {
                        Label(NSLocalizedString("settings.agents.download_skill", comment: ""), systemImage: "arrow.down.doc")
                    }
                }
            }
        } header: {
            Text(NSLocalizedString("settings.agents.your_agents", comment: ""))
        }
    }

    @ViewBuilder
    private func agentSection(_ row: AgentRuntimeRow, layout: AgentConnectionsLayout) -> some View {
        let mode = model.mode(for: row)
        let ownership = mode.ownership
        let attached = layout.attached(to: row.id)
        let status = model.status(for: row, attached: attached, webhookActive: layout.webhookActive)

        Section {
            HStack(spacing: Theme.spacing12) {
                agentIcon(row)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label)
                    Text("\(row.identityMailbox(for: mode))@\(Brand.agentEmailDomain)")
                        .font(Theme.Typography.caption2())
                        .foregroundStyle(.secondary)
                    // Core's one rule (ADEV-437), the same word web and the pickers show.
                    if let status {
                        AgentStatusBadge(status: status)
                    }
                }
                Spacer(minLength: 0)
                if model.savingRowID == row.id {
                    ProgressView().controlSize(.small)
                }
                // One action: Connect when Not connected, Manage when Connected (design spec).
                Button(ConnectionFlowCopy.text(status?.connected == true ? "manage" : "connect")) {
                    flow = .connectAgent(rowID: row.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Picker("", selection: Binding(
                get: { ownership },
                set: { newValue in _Concurrency.Task { await model.select(newValue, for: row) } }
            )) {
                ForEach(row.availableOwnerships) { candidate in
                    Text(candidate.localizedLabel).tag(candidate)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(model.savingRowID != nil)

            // A harness-only agent has exactly one transport, so the picker would be a choice
            // between one thing — the same reason web omits it.
            if ownership == .user && !row.isHarnessOnly {
                Picker(NSLocalizedString("settings.agents.transport", comment: ""), selection: Binding(
                    get: { model.transport(for: row) ?? .polling },
                    set: { newValue in
                        if newValue == .sse {
                            showCustomAgents = true
                        } else {
                            _Concurrency.Task { await model.select(newValue, for: row) }
                        }
                    }
                )) {
                    ForEach(row.availableTransports) { transport in
                        Label(transport.localizedLabel, systemImage: transport.systemImage).tag(transport)
                    }
                }
                .disabled(model.savingRowID != nil)
            }

            modeContent(mode, row: row)

            // The connections that work as this agent: here and nowhere else (ADEV-442).
            ConnectionRows(connections: attached, model: connections)
        }
        .opacity(mode == .off ? 0.65 : 1)
    }

    @ViewBuilder
    private func modeContent(_ mode: AgentExecutionMode, row: AgentRuntimeRow) -> some View {
        switch mode {
        case .api:
            Text(String(format: NSLocalizedString("settings.agents.api_description", comment: ""), Brand.appName))
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
            if row.usesOAuth {
                copilotConnection
            } else {
                apiKeyEditor(row)
            }

        case .polling:
            Text(String(format: NSLocalizedString("settings.agents.polling_description", comment: ""), row.label))
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
            Text(NSLocalizedString("settings.agents.polling_guide_hint", comment: ""))
                .font(Theme.Typography.caption2())
                .foregroundStyle(.secondary)
            if row.usesOAuth && capabilities.capabilities.integrations.mcp {
                // The Copilot app / GitHub.com cloud agent is one of Copilot's harnesses, so its
                // token + repository MCP setup lives inside this row, not at page level.
                NavigationLink(destination: CopilotCloudAgentScreen()) {
                    Label(NSLocalizedString("settings.agents.copilot_cloud.title", comment: ""),
                          systemImage: "cloud.fill")
                }
            }

        case .webhook:
            Text(NSLocalizedString("settings.agents.webhook_description", comment: ""))
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
            NavigationLink(destination: WebhookSettingsScreen()) {
                Label(NSLocalizedString("settings.agents.webhook.configure", comment: ""),
                      systemImage: "point.3.connected.trianglepath.dotted")
            }

        case .off:
            Text(String(format: NSLocalizedString("settings.agents.off_description", comment: ""), Brand.appName))
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
        }
    }

    private func customAgentsSection(layout: AgentConnectionsLayout) -> some View {
        Section {
            NavigationLink(destination: CustomAgentsScreen()) {
                HStack(spacing: Theme.spacing12) {
                    Image("ai-openclaw")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30, height: 30)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(NSLocalizedString("settings.agents.custom.title", comment: ""))
                        Text(NSLocalizedString("settings.agents.custom.subtitle", comment: ""))
                            .font(Theme.Typography.caption2())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ConnectionRows(connections: layout.attached(to: CoreRules.customAgentsRowKey), model: connections)
        }
    }

    private var assistantModelSection: some View {
        Section {
            NavigationLink(destination: DefaultAgentPickerView()) {
                Label {
                    Text(String(format: NSLocalizedString("settings.agents.model.title", comment: ""), Brand.appName))
                } icon: {
                    if let character = Brand.characterImage {
                        Image(character)
                    } else {
                        Image(systemName: "sparkles")
                    }
                }
            }
        } footer: {
            Text(String(format: NSLocalizedString("settings.agents.model.description", comment: ""), Brand.appName))
        }
    }

    private var githubSection: some View {
        GitHubConnectionSection()
    }

    // MARK: - Pieces

    @ViewBuilder
    private func agentIcon(_ row: AgentRuntimeRow) -> some View {
        if let asset = row.imageAsset, UIImage(named: asset) != nil {
            Image(asset)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .clipShape(Circle())
        } else {
            Image(systemName: row.fallbackSystemImage)
                .frame(width: 30, height: 30)
                .foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder
    private var copilotConnection: some View {
        Text(NSLocalizedString(
            model.copilotConnected ? "settings.agents.copilot_connected" : "settings.agents.copilot_disconnected",
            comment: ""
        ))
        .font(Theme.Typography.caption1())

        if model.isPollingCopilot {
            HStack {
                ProgressView().controlSize(.small)
                Text(NSLocalizedString("settings.agents.copilot_waiting", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }
        } else {
            Button {
                if model.copilotConnected {
                    _Concurrency.Task { await model.disconnectCopilot() }
                } else {
                    connectCopilot()
                }
            } label: {
                Label(
                    NSLocalizedString(
                        model.copilotConnected ? "settings.agents.copilot_disconnect" : "settings.agents.copilot_connect",
                        comment: ""
                    ),
                    systemImage: "chevron.left.forwardslash.chevron.right"
                )
            }
        }
    }

    /// GitHub OAuth in an in-app session. The server-side callback ends on a "return to the app"
    /// page rather than an app-scheme redirect, so the session closes by hand and the status is
    /// polled afterwards.
    private func connectCopilot() {
        _Concurrency.Task {
            do {
                let url = try await model.copilotAuthorizationURL()
                _ = try? await OAuthWebConnector.shared.present(url: url, callbackScheme: Brand.urlScheme)
                await model.pollCopilotStatus(maxAttempts: 10)
            } catch {
                model.setupErrorMessage = AgentHubErrors.message(error)
            }
        }
    }

    @ViewBuilder
    private func apiKeyEditor(_ row: AgentRuntimeRow) -> some View {
        let status = model.keyStatuses[row.service]
        let isEditing = status?.hasKey != true || editingKeyServices.contains(row.service)
        let isBusy = model.keyOperationService == row.service

        if isEditing {
            SecureField(
                status?.hasKey == true
                    ? NSLocalizedString("settings.agents.key_replace_placeholder", comment: "")
                    : (AIService(rawValue: row.service)?.keyPlaceholder ?? NSLocalizedString("settings.agents.manage_key", comment: "")),
                text: Binding(
                    get: { keyInputs[row.service] ?? "" },
                    set: { keyInputs[row.service] = $0 }
                )
            )
            .textContentType(.password)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)

            HStack {
                Button {
                    let key = keyInputs[row.service] ?? ""
                    _Concurrency.Task {
                        await model.saveKey(key, for: row.service)
                        if model.actionErrorMessage == nil {
                            keyInputs[row.service] = ""
                            editingKeyServices.remove(row.service)
                        }
                    }
                } label: {
                    if isBusy {
                        ProgressView()
                    } else {
                        Label(NSLocalizedString("actions.save", comment: ""), systemImage: "checkmark")
                    }
                }
                .disabled((keyInputs[row.service] ?? "").isEmpty || isBusy)

                if status?.hasKey == true {
                    Button(NSLocalizedString("actions.cancel", comment: "")) {
                        editingKeyServices.remove(row.service)
                        keyInputs[row.service] = ""
                    }
                    .disabled(isBusy)
                }
            }
        } else {
            HStack {
                Image(systemName: status?.isValid == false ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(status?.isValid == false ? .red : .green)
                if let preview = status?.keyPreview {
                    Text(preview).font(.system(.caption, design: .monospaced))
                }
                Spacer()
                if isBusy {
                    ProgressView()
                } else {
                    Button(NSLocalizedString("settings.agents.test_key", comment: "")) {
                        _Concurrency.Task { await model.testKey(for: row.service) }
                    }
                    Button(NSLocalizedString("actions.update", comment: "")) {
                        editingKeyServices.insert(row.service)
                    }
                    Button(NSLocalizedString("actions.delete", comment: ""), role: .destructive) {
                        _Concurrency.Task {
                            await model.deleteKey(for: row.service)
                            editingKeyServices.insert(row.service)
                        }
                    }
                }
            }
            .font(Theme.Typography.caption1())
            .buttonStyle(.borderless)
        }

        HStack(spacing: Theme.spacing4) {
            Text(NSLocalizedString("settings.agents.key_footer", comment: ""))
            if let docs = AIService(rawValue: row.service)?.documentationURL {
                Button(NSLocalizedString("settings.agents.get_key", comment: "")) { openURL(docs) }
                    .buttonStyle(.borderless)
            }
        }
        .font(Theme.Typography.caption2())
        .foregroundStyle(.secondary)
    }
}

#Preview {
    NavigationStack {
        AgentHubView()
    }
}
