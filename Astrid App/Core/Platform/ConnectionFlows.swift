//  ConnectionFlows.swift
//  Connect an agent, and Add a connection, on the Agents & Connections screen (iOS ADEV-467),
//  written once for iOS and Mac like the other hub sub-screens (AITD-405).
//
//  Both are drawn from core's connection catalog (`ConnectionCatalogRules`): the entries, their
//  at most three steps (the last is always Test) and the snippet to paste are core's, the same
//  ones web's page shows (astrid-web `components/Settings/ConnectionFlows.tsx`). The design spec
//  is astrid-web `docs/specs/DESIGN_SYSTEM.md`, "Agents & Connections screen".

import AstridCore
import SwiftUI

// MARK: - Which flow is open

enum ConnectionFlow: Identifiable, Equatable {
    /// An agent row's Connect (Not connected) or Manage (Connected).
    case connectAgent(rowID: String)
    /// A section's Add: "Can access Astrid" (inbound) or "Astrid can access" (outbound).
    case add(inbound: Bool)

    var id: String {
        switch self {
        case .connectAgent(let rowID): return "connect:\(rowID)"
        case .add(let inbound): return inbound ? "add:inbound" : "add:outbound"
        }
    }
}

enum ConnectionFlowCopy {
    static func text(_ key: String) -> String { NSLocalizedString("settings.agents_connections.\(key)", comment: "") }
    static func format(_ key: String, _ args: CVarArg...) -> String { String(format: text(key), arguments: args) }
    static func address(_ mailbox: String) -> String { "\(mailbox)@\(Brand.agentEmailDomain)" }
}

/// The sheet a flow opens in, with its own navigation so each step pushes.
struct ConnectionFlowSheet: View {
    let flow: ConnectionFlow
    @ObservedObject var hub: AgentHubModel
    @ObservedObject var connections: ConnectionsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(ConnectionFlowCopy.text("done")) { dismiss() }
                    }
                }
        }
        .agentHubNestedSheetSize()
    }

    @ViewBuilder private var content: some View {
        switch flow {
        case .connectAgent(let rowID):
            if let row = hub.rows.first(where: { $0.id == rowID }) {
                ConnectAgentView(row: row, hub: hub, connections: connections)
            }
        case .add(let inbound):
            AddConnectionView(inbound: inbound, somethingElse: false, hub: hub, connections: connections)
        }
    }
}

// MARK: - Connect an agent

/// Connect and Manage on an agent row. Who runs it is chosen on the row (ADEV-1222), so this is
/// only that choice's part: the setup steps and the guide, or the key Astrid runs it with. The
/// connections that work as the agent are here too, because the row's button is how they are reached.
struct ConnectAgentView: View {
    let row: AgentRuntimeRow
    @ObservedObject var hub: AgentHubModel
    @ObservedObject var connections: ConnectionsModel
    @StateObject private var capabilities = ServerCapabilityService.shared
    @StateObject private var ownAgents = CustomAgentsModel()
    /// The shared agent rather than one of their own.
    @State private var choseShared = false

    /// The kind of agent of your own this row can have, or nil when this server has none.
    private var ownKind: String? {
        guard hub.mode(for: row) == .polling, capabilities.capabilities.integrations.customAgents else { return nil }
        return AgentKinds.kind(forMailbox: row.pollMailbox)
    }

    var body: some View {
        let attached = connections.layout.attached(to: row.id)
        Form {
            if let message = hub.actionErrorMessage ?? hub.setupErrorMessage {
                Section {
                    Text(message).font(Theme.Typography.caption1()).foregroundStyle(Theme.errorInk)
                }
            }
            switch hub.mode(for: row) {
            case .polling:
                setupSteps
            case .webhook:
                webhookServer
            case .api:
                Section { AgentCredentialEditor(row: row, model: hub) }
            case .off:
                EmptyView()
            }
            if !attached.isEmpty {
                Section { ConnectionRows(connections: attached, model: connections) }
            }
        }
        .agentHubScreenChrome(ConnectionFlowCopy.format("connect_title", row.label))
        .connectionActions(connections)
        .task(id: ownKind) {
            if ownKind != nil { await ownAgents.load() }
        }
    }

    /// Whose agent it is first, for someone with none of their own yet, then the steps (ADEV-1382).
    @ViewBuilder private var setupSteps: some View {
        switch ownAgents.setupStage(kind: ownKind, choseShared: choseShared) {
        case .loading:
            Section { ProgressView().controlSize(.small) }
        case .ask:
            if let ownKind {
                OwnAgentChoice(row: row, kind: ownKind, model: ownAgents) { choseShared = true }
            }
        case .steps(let ownName):
            steps(ownName: ownName)
        }
    }

    /// The same steps for both: a tool that signs in as you finds your own agent's work first
    /// (astrid-web docs/specs/TEAM_AGENTS.md).
    @ViewBuilder private func steps(ownName: String?) -> some View {
        if let entry = ConnectionCatalogRules.harnessEntry(forMailbox: row.pollMailbox,
                                                           in: ConnectionCatalogRules.catalog(),
                                                           integrations: capabilities.capabilities.integrations) {
            ConnectionStepsView(entry: entry, mailbox: row.pollMailbox, agentRow: row, ownAgentName: ownName,
                                hub: hub, connections: connections)
        } else {
            Section { Text(ConnectionFlowCopy.format("no_steps", row.label)).foregroundStyle(.secondary) }
        }
        // Only when it was made just now: it is on no list yet.
        if ownName != nil, ownAgents.registrationResult != nil {
            Section {
                Text(NSLocalizedString("agents.personal.setup.add_to_list", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }
        }
        if capabilities.capabilities.integrations.mcp {
            Section {
                if row.usesOAuth {
                    // Copilot on GitHub.com is one of Copilot's harnesses, with a token and a
                    // repository setup of its own.
                    NavigationLink(CopilotCloudAgentScreen.title) { CopilotCloudAgentScreen() }
                }
                AgentGuideLinks()
            }
        }
    }

    /// An agent already on a webhook server keeps it, and its settings are here.
    private var webhookServer: some View {
        Section {
            NavigationLink(NSLocalizedString("settings.agents.webhook.configure", comment: "")) { WebhookSettingsScreen() }
            AgentTestRow(row: row, hub: hub, connections: connections)
        }
    }
}

// MARK: - Add

/// A flat, searchable list of names, then "Something else" (design spec, "Add").
struct AddConnectionView: View {
    let inbound: Bool
    /// The entries behind "Something else" rather than the main list.
    let somethingElse: Bool
    @ObservedObject var hub: AgentHubModel
    @ObservedObject var connections: ConnectionsModel
    @StateObject private var capabilities = ServerCapabilityService.shared
    @State private var query = ""
    @State private var editingOAuthApp = false

    private var entries: [ConnectionCatalogEntry] {
        ConnectionCatalogRules.addList(ConnectionCatalogRules.catalog(), inbound: inbound, query: query,
                                       somethingElse: somethingElse,
                                       integrations: capabilities.capabilities.integrations)
    }

    var body: some View {
        Form {
            Section {
                if entries.isEmpty && !query.isEmpty {
                    Text(ConnectionFlowCopy.text("add_empty")).foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    NavigationLink {
                        destination(for: entry)
                    } label: {
                        FlowChoiceLabel(title: entry.name, description: entry.description)
                    }
                }
                if somethingElse {
                    Button { editingOAuthApp = true } label: {
                        FlowChoiceLabel(title: ConnectionFlowCopy.text("oauth_app"),
                                        description: ConnectionFlowCopy.text("oauth_app_description"))
                    }
                    .buttonStyle(.plain)
                } else if inbound {
                    // Always last, never a top-level choice of its own (design spec).
                    NavigationLink {
                        AddConnectionView(inbound: true, somethingElse: true, hub: hub, connections: connections)
                    } label: {
                        FlowChoiceLabel(title: ConnectionFlowCopy.text("something_else"),
                                        description: ConnectionFlowCopy.text("something_else_description"))
                    }
                }
            }
        }
        .searchable(text: $query, prompt: ConnectionFlowCopy.text("search"))
        .agentHubScreenChrome(somethingElse
                              ? ConnectionFlowCopy.text("something_else")
                              : ConnectionFlowCopy.format(inbound ? "add_title_inbound" : "add_title_outbound",
                                                          Brand.appName))
        .sheet(isPresented: $editingOAuthApp) {
            OAuthClientEditorScreen(mode: .create) {
                editingOAuthApp = false
                _Concurrency.Task { await connections.load() }
            } onCancel: {
                editingOAuthApp = false
            }
        }
    }

    @ViewBuilder private func destination(for entry: ConnectionCatalogEntry) -> some View {
        if ConnectionCatalogRules.asksWorksAs(entry) {
            WorksAsView(entry: entry, hub: hub, connections: connections)
        } else {
            Form {
                ConnectionStepsView(entry: entry,
                                    mailbox: entry.worksAs.user ? nil : ConnectionCatalogRules.agentMailboxes(entry).first,
                                    agentRow: nil, hub: hub, connections: connections)
            }
            .agentHubScreenChrome(entry.name)
        }
    }
}

/// "Does it work as you or as an agent?" An agent choice files the connection on that agent's row.
struct WorksAsView: View {
    let entry: ConnectionCatalogEntry
    @ObservedObject var hub: AgentHubModel
    @ObservedObject var connections: ConnectionsModel

    var body: some View {
        Form {
            Section {
                Text(ConnectionFlowCopy.format("works_as_title", entry.name))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
                link(mailbox: nil,
                     title: ConnectionFlowCopy.text("works_as_me"),
                     description: ConnectionFlowCopy.text("works_as_me_description"))
                ForEach(ConnectionCatalogRules.agentMailboxes(entry), id: \.self) { mailbox in
                    link(mailbox: mailbox,
                         title: ConnectionFlowCopy.format("works_as_agent", ConnectionFlowCopy.address(mailbox)),
                         description: ConnectionFlowCopy.text("works_as_agent_description"))
                }
            }
        }
        .agentHubScreenChrome(entry.name)
    }

    private func link(mailbox: String?, title: String, description: String) -> some View {
        NavigationLink {
            Form {
                ConnectionStepsView(entry: entry, mailbox: mailbox, agentRow: nil, hub: hub, connections: connections)
            }
            .agentHubScreenChrome(entry.name)
        } label: {
            FlowChoiceLabel(title: title, description: description)
        }
    }
}

// MARK: - The steps

/// One entry's steps, in order, with what each needs: the snippet to paste, an access key made
/// once, a provider key field. The last step is Test.
struct ConnectionStepsView: View {
    let entry: ConnectionCatalogEntry
    /// The agent the connection works as, or nil for the person themself.
    let mailbox: String?
    /// The agent row this flow connects, when it came from one.
    let agentRow: AgentRuntimeRow?
    /// Your own agent's name, when these steps connect it rather than the shared one (ADEV-1382).
    var ownAgentName: String?
    @ObservedObject var hub: AgentHubModel
    @ObservedObject var connections: ConnectionsModel
    @State private var key = ""
    @State private var openedAt = Date()

    /// The agent row Test reports on: the one this came from, else the one the mailbox belongs to.
    private var testRow: AgentRuntimeRow? {
        agentRow ?? mailbox.flatMap { mailbox in
            hub.rows.first { $0.pollMailbox == mailbox || $0.modeMailbox == mailbox }
        }
    }

    var body: some View {
        Section {
            if let mailbox {
                Text(ConnectionFlowCopy.format("works_as_agent", ownAgentName ?? ConnectionFlowCopy.address(mailbox)))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(entry.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                    Text("\(index + 1).").foregroundStyle(.secondary)
                    Text(step.text)
                }
                .font(Theme.Typography.body())
            }
        }

        need

        Section {
            if entry.method == "provider-key", let service = entry.service {
                ProviderKeyTestRow(service: service, hub: hub)
            } else if let testRow {
                AgentTestRow(row: testRow, hub: hub, connections: connections)
            } else {
                ConnectionReachedTestRow(since: openedAt, connections: connections)
            }
        }
    }

    /// What the steps ask the person to do here.
    @ViewBuilder private var need: some View {
        switch entry.method {
        case "provider-key":
            if let service = entry.service {
                Section {
                    SecureField(entry.keyPlaceholder ?? "", text: $key)
                        .textContentType(.password)
                    Button(NSLocalizedString("actions.save", comment: "")) {
                        let typed = key
                        key = ""
                        _Concurrency.Task { await hub.saveKey(typed, for: service) }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || hub.keyOperationService != nil)
                    if let docs = entry.keyDocsUrl.flatMap(URL.init(string:)) {
                        Link(docs.host ?? docs.absoluteString, destination: docs)
                    }
                }
            }
        case "authorize":
            GitHubConnectionSection()
        default:
            if entry.id == "custom-agent" {
                Section {
                    NavigationLink(CustomAgentsScreen.title) { CustomAgentsScreen() }
                }
            } else {
                if entry.id == "webhook-server" {
                    Section {
                        NavigationLink(WebhookSettingsScreen.title) { WebhookSettingsScreen() }
                    }
                } else if entry.method == "access-key",
                          let preset = entry.credential?.preset.flatMap(OAuthClientPreset.init(rawValue:)) {
                    Section {
                        TransportCredentialsButton(
                            preset: preset,
                            agent: mailbox ?? ConnectionCatalogRules.agentMailboxes(entry).first ?? "claude",
                            title: ConnectionFlowCopy.text("make_key"))
                    }
                }
                if let snippet = ConnectionCatalogRules.snippet(entry, origin: Constants.API.baseURL, mailbox: mailbox) {
                    Section(ConnectionFlowCopy.text("paste_this")) {
                        CopyableCodeBlock(code: snippet)
                    }
                }
            }
        }
    }
}

// MARK: - Test

/// Test for an agent: reload, then core's Connected / Not connected for its row.
struct AgentTestRow: View {
    let row: AgentRuntimeRow
    @ObservedObject var hub: AgentHubModel
    @ObservedObject var connections: ConnectionsModel
    @State private var result: AgentRowStatus?
    @State private var testing = false

    var body: some View {
        HStack {
            Button(ConnectionFlowCopy.text("test")) {
                testing = true
                _Concurrency.Task {
                    async let agents: Void = hub.load()
                    async let list: Void = connections.load()
                    _ = await (agents, list)
                    let layout = connections.layout
                    result = hub.status(for: row, attached: layout.attached(to: row.id),
                                        webhookActive: layout.webhookActive)
                    testing = false
                }
            }
            .disabled(testing)
            Spacer()
            if testing { ProgressView().controlSize(.small) }
            else if let result { AgentStatusBadge(status: result) }
        }
    }
}

/// Test for a provider key: the server tries it.
struct ProviderKeyTestRow: View {
    let service: String
    @ObservedObject var hub: AgentHubModel
    @State private var result: TestAPIKeyResponse?

    var body: some View {
        HStack {
            Button(ConnectionFlowCopy.text("test")) {
                _Concurrency.Task { result = await hub.testKey(for: service) }
            }
            .disabled(hub.keyOperationService != nil || hub.keyStatuses[service]?.hasKey != true)
            Spacer()
            if hub.keyOperationService == service { ProgressView().controlSize(.small) }
            else if let result {
                AgentStatusBadge(status: AgentRowStatus(
                    connected: result.success,
                    statusKey: result.success ? "agents.status.connected" : "agents.status.not_connected",
                    lastSeen: nil))
            }
        }
        if let error = result?.error {
            Text(error).font(Theme.Typography.caption1()).foregroundStyle(Theme.errorInk)
        }
    }
}

/// Test for a connection that works as the person: has anything reached Astrid through a
/// connection since this flow opened?
struct ConnectionReachedTestRow: View {
    let since: Date
    @ObservedObject var connections: ConnectionsModel
    @State private var reached: Bool?

    var body: some View {
        HStack {
            Button(ConnectionFlowCopy.text("test")) {
                _Concurrency.Task {
                    await connections.load()
                    reached = connections.connections.contains { connection in
                        connection.status == .active
                            && (ConnectionDates.date(connection.lastUsedAt).map { $0 >= since } ?? false)
                    }
                }
            }
            .disabled(connections.isLoading && reached != nil)
            Spacer()
            if let reached {
                AgentStatusBadge(status: AgentRowStatus(
                    connected: reached,
                    statusKey: reached ? "agents.status.connected" : "agents.status.not_connected",
                    lastSeen: nil))
            }
        }
        if reached == false {
            Text(ConnectionFlowCopy.format("not_reached", Brand.appName))
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Pieces

struct FlowChoiceLabel: View {
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text(title).font(Theme.Typography.body())
            Text(description)
                .font(Theme.Typography.caption1())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
