//  ConnectionsScreen.swift
//  The connection pieces of the one Agents & Connections screen (ADEV-442), written once for
//  iOS and Mac like the Agent Hub sub-screens (AITD-405).
//
//  There used to be a Connections screen of its own beside AI Agents. Web merged the two into
//  Agents & Connections (astrid-web `docs/specs/AGENTS_AND_CONNECTIONS.md`), and Jon asked for the
//  same on every interface (2026-11-29). Now each connection is drawn in exactly one place on the
//  agents screen, decided by astrid-core (`AgentConnectionsLayout`): on the agent row it works as,
//  under "Can access Astrid", or under "Astrid can access".
//
//  Making a connection and fixing a redirect URI stay here on the phone (AITD-419). The rest of
//  the developer console (API tester, secret regeneration, scope groups) is on the web, reachable
//  from the "Can access" section.

import AstridCore
import SwiftUI

// MARK: - Words and rules

enum AgentConnectionsCopy {
    static var title: String { NSLocalizedString("settings.agents_connections.title", comment: "") }
    static var canAccessAstrid: String {
        String(format: NSLocalizedString("settings.agents_connections.can_access_app", comment: ""), Brand.appName)
    }
    static var astridCanAccess: String {
        String(format: NSLocalizedString("settings.agents_connections.app_can_access", comment: ""), Brand.appName)
    }

    /// Core's status word ("Connected" / "Not connected"), in the person's language.
    static func status(_ status: AgentRowStatus) -> String {
        NSLocalizedString(status.statusKey, comment: "")
    }

    /// "Last seen <date>", or nil when never seen.
    static func lastSeen(_ status: AgentRowStatus) -> String? {
        guard status.lastSeen != nil else { return nil }
        return String(format: NSLocalizedString("settings.connections.last_used", comment: ""),
                      ConnectionDates.display(status.lastSeen))
    }
}

enum ConnectionEditing {
    /// The client id an Edit button would write to, or nil when this row is not one to edit here.
    ///
    /// Two conditions, each for its own reason: only an `oauthClient` has redirect URIs to change,
    /// and a row whose `detail.clientId` the server did not send is one this build cannot address.
    /// A row `manageIn: "agents"` is a transport the agent row's own editor owns (the webhook
    /// screen), and editing it from two places is how the two come to disagree.
    static func editableClientId(_ connection: Connection) -> String? {
        guard connection.kind == .oauthClient, !connection.managedOnAgentsPage else { return nil }
        guard let clientId = connection.detail?.clientId, !clientId.isEmpty else { return nil }
        return clientId
    }
}

// MARK: - The status on an agent row

/// Connected / Not connected, told apart by shape as well as colour (design spec), and when the
/// agent was last seen.
struct AgentStatusBadge: View {
    let status: AgentRowStatus

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            Image(systemName: status.connected ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(status.connected ? Theme.successInk : Color.secondary)
            Text(AgentConnectionsCopy.status(status))
                .foregroundStyle(status.connected ? Theme.successInk : Color.secondary)
            if let lastSeen = AgentConnectionsCopy.lastSeen(status) {
                Text("· \(lastSeen)").foregroundStyle(.secondary)
            }
        }
        .font(Theme.Typography.caption2())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Rows

/// Connections as rows with their Edit and Revoke, for an agent row or one of the two sections.
struct ConnectionRows: View {
    let connections: [Connection]
    @ObservedObject var model: ConnectionsModel

    var body: some View {
        ForEach(connections) { row in
            ConnectionRow(
                connection: row,
                ownerBadge: row.kind == .oauthClient || row.kind == .authorizedApp ? row.ownerLabel : nil,
                isRevoking: model.revokingIDs.contains(row.id),
                onEdit: ConnectionEditing.editableClientId(row).map { clientId in
                    { model.editorMode = .edit(clientId: clientId) }
                },
                onRevoke: { model.pendingRevoke = row }
            )
        }
    }
}

/// "Can access Astrid" and "Astrid can access", the two sections under the agents. Each is
/// always drawn, with its empty line and its Add (design spec), which opens core's catalog.
struct AgentConnectionsSections: View {
    let layout: AgentConnectionsLayout
    @ObservedObject var model: ConnectionsModel
    /// Open Add for "Can access Astrid" (true) or "Astrid can access" (false), ADEV-467.
    let onAdd: (_ inbound: Bool) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let errorMessage = model.errorMessage {
            Section {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.red)
                if model.requiresWebSession {
                    WebSessionRequiredRow()
                }
            }
        }

        Section {
            if layout.accessAstrid.isEmpty && !model.isLoading {
                Text(NSLocalizedString("settings.connections.empty", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }
            ConnectionRows(connections: layout.accessAstrid, model: model)
            Button {
                onAdd(true)
            } label: {
                Label(ConnectionFlowCopy.text("add"), systemImage: "plus")
            }
            if let web = AgentHubLinks.webConnections(origin: Constants.API.baseURL) {
                Button {
                    openURL(web)
                } label: {
                    FlowChoiceLabel(title: ConnectionFlowCopy.text("api"),
                                    description: ConnectionFlowCopy.text("api_description"))
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text(AgentConnectionsCopy.canAccessAstrid)
        }

        Section(AgentConnectionsCopy.astridCanAccess) {
            if layout.astridAccesses.isEmpty && !model.isLoading {
                Text(NSLocalizedString("settings.connections.empty", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }
            ConnectionRows(connections: layout.astridAccesses, model: model)
            Button {
                onAdd(false)
            } label: {
                Label(ConnectionFlowCopy.text("add"), systemImage: "plus")
            }
        }
    }
}

// MARK: - Edit and revoke

extension View {
    /// The new/edit sheet and the revoke confirmation, for every `ConnectionRows` on the screen.
    ///
    /// `isActive` is false while a sheet with `ConnectionRows` of its own covers the screen: both
    /// watch one model, and only the one on top can present.
    func connectionActions(_ model: ConnectionsModel, isActive: Bool = true) -> some View {
        modifier(ConnectionActions(model: model, isActive: isActive))
    }
}

private struct ConnectionActions: ViewModifier {
    @ObservedObject var model: ConnectionsModel
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { isActive ? model.editorMode : nil },
                set: { model.editorMode = $0 }
            )) { mode in
                OAuthClientEditorScreen(mode: mode) {
                    model.editorMode = nil
                    _Concurrency.Task { await model.load() }
                } onCancel: {
                    model.editorMode = nil
                }
            }
            .confirmationDialog(
                NSLocalizedString("settings.connections.revoke", comment: ""),
                isPresented: Binding(
                    get: { isActive && model.pendingRevoke != nil },
                    set: { if !$0 { model.pendingRevoke = nil } }
                ),
                titleVisibility: .visible,
                presenting: model.pendingRevoke
            ) { row in
                Button(NSLocalizedString("settings.connections.revoke", comment: ""), role: .destructive) {
                    _Concurrency.Task { await model.revoke(row) }
                }
            } message: { row in
                Text(String(
                    format: NSLocalizedString(
                        row.kind == .customAgent
                            ? "settings.connections.remove_agent_confirm"
                            : "settings.connections.revoke_confirm",
                        comment: ""
                    ),
                    row.name
                ))
            }
    }
}

// MARK: - One row

struct ConnectionRow: View {
    let connection: Connection
    /// Whose app this is, when the section is grouped by category and the row is an app —
    /// "Yours" / "Third-party" / "Agent". nil draws nothing; see `ConnectionSection`.
    let ownerBadge: String?
    let isRevoking: Bool
    let onEdit: (() -> Void)?
    let onRevoke: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            HStack(alignment: .firstTextBaseline) {
                Text(connection.name.isEmpty ? connection.kind.localizedLabel : connection.name)
                    .font(Theme.Typography.body())
                    .lineLimit(1)
                if let ownerBadge {
                    Text(ownerBadge)
                        .font(Theme.Typography.caption2())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Theme.spacing4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
                Spacer()
                Text(connection.status.localizedLabel)
                    .font(Theme.Typography.caption2())
                    .foregroundStyle(connection.status == .active ? Color.green : Color.secondary)
            }

            Text(String(
                format: NSLocalizedString("settings.connections.acts_as", comment: ""),
                connection.actsAs ?? NSLocalizedString("settings.connections.acts_as_you", comment: "")
            ))
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)

            if !connection.scopes.isEmpty {
                Text(connection.scopes.joined(separator: " · "))
                    .font(Theme.Typography.caption2())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Text(ConnectionDates.summary(for: connection))
                .font(Theme.Typography.caption2())
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                if isRevoking {
                    ProgressView().controlSize(.small)
                } else {
                    if let onEdit {
                        Button(action: onEdit) {
                            Label(NSLocalizedString("settings.connections.edit", comment: ""), systemImage: "pencil")
                                .font(Theme.Typography.caption1())
                        }
                        .buttonStyle(.borderless)
                    }
                    if connection.revocable {
                        Button(role: .destructive, action: onRevoke) {
                            Label(NSLocalizedString("settings.connections.revoke", comment: ""), systemImage: "xmark.shield")
                                .font(Theme.Typography.caption1())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(connection.status == .active ? 1 : 0.7)
    }
}

// MARK: - Dates

/// The server sends ISO 8601 strings; the screen shows the user's short date, or "never".
enum ConnectionDates {
    private static let parsers: [ISO8601DateFormatter] = {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return [fractional, plain]
    }()

    static func date(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        for parser in parsers {
            if let date = parser.date(from: iso) { return date }
        }
        return nil
    }

    static func display(_ iso: String?) -> String {
        guard let date = date(iso) else { return NSLocalizedString("settings.connections.never", comment: "") }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func summary(for connection: Connection) -> String {
        var parts = [
            String(format: NSLocalizedString("settings.connections.created", comment: ""), display(connection.createdAt)),
            String(format: NSLocalizedString("settings.connections.last_used", comment: ""), display(connection.lastUsedAt)),
        ]
        if let expiresAt = connection.expiresAt {
            parts.append(String(format: NSLocalizedString("settings.connections.expires", comment: ""), display(expiresAt)))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Minted transport credentials (shown once)

extension MintedOAuthClient: Identifiable {
    var id: String { clientId }
}

/// Makes a preset's client credentials and shows them, once. The one way a screen offers this: a
/// button that minted by itself could forget to show the secret, and one did (ADEV-1315).
struct TransportCredentialsButton: View {
    let preset: OAuthClientPreset
    let agent: String
    var title = NSLocalizedString("settings.agents.webhook.create_credentials", comment: "")
    /// Only the webhook settings also hand out a second secret to mention.
    var needsWebhookSecret = false
    @StateObject private var credentials = TransportCredentialsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Button {
                _Concurrency.Task { await credentials.mint(preset: preset, agent: agent) }
            } label: {
                HStack {
                    Label(title, systemImage: "key.fill")
                    if credentials.isMinting { ProgressView().controlSize(.small) }
                }
            }
            .disabled(credentials.isMinting)
            .accessibilityIdentifier("credentials.create.\(preset.rawValue)")
            if let errorMessage = credentials.errorMessage {
                Text(errorMessage).font(Theme.Typography.caption1()).foregroundStyle(Theme.errorInk)
            }
            if credentials.requiresWebSession {
                WebSessionRequiredRow()
            }
        }
        .sheet(item: $credentials.minted) { minted in
            TransportCredentialsSheet(minted: minted, needsWebhookSecret: needsWebhookSecret) {
                credentials.minted = nil
            }
        }
    }
}

/// The one-time reveal of a transport's client credentials, the same shape as Custom Agent
/// registration's sheet so a secret is presented one way wherever it appears.
struct TransportCredentialsSheet: View {
    let minted: MintedOAuthClient
    var needsWebhookSecret = false
    let onDone: () -> Void
    @State private var copiedField: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(NSLocalizedString("settings.agents.webhook.credentials_warning", comment: ""), systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.Typography.body())
                        .foregroundColor(.orange)
                }
                Section {
                    CredentialCopyRow(
                        label: NSLocalizedString("settings.openclaw.credential.client_id", comment: ""),
                        value: minted.clientId, fieldId: "clientId", copiedField: $copiedField
                    )
                    CredentialCopyRow(
                        label: NSLocalizedString("settings.openclaw.credential.client_secret", comment: ""),
                        value: minted.clientSecret, fieldId: "clientSecret", copiedField: $copiedField, isSecret: true
                    )
                }
                if needsWebhookSecret {
                    Section {
                        Text(NSLocalizedString("settings.agents.webhook.credentials_needs_both", comment: ""))
                            .font(Theme.Typography.caption1())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .agentHubScreenChrome(NSLocalizedString("settings.agents.webhook.credentials_title", comment: ""))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("actions.done", comment: ""), action: onDone)
                }
            }
        }
        .agentHubNestedSheetSize()
    }
}

struct CredentialCopyRow: View {
    let label: String
    let value: String
    let fieldId: String
    @Binding var copiedField: String?
    var isSecret = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Theme.Typography.caption2())
                .foregroundStyle(.secondary)
            HStack {
                Text(value)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(isSecret ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    PlatformPasteboard.copy(value)
                    copiedField = fieldId
                    _Concurrency.Task {
                        try? await _Concurrency.Task.sleep(for: .seconds(2))
                        if copiedField == fieldId { copiedField = nil }
                    }
                } label: {
                    Image(systemName: copiedField == fieldId ? "checkmark" : "doc.on.doc")
                        .foregroundColor(copiedField == fieldId ? .green : Theme.accent)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}
