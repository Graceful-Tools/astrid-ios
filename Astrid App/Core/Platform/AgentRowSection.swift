//  AgentRowSection.swift
//  One agent on the Agents & Connections screen, drawn once for iPhone, iPad and Mac (ADEV-1222).
//
//  The design spec is astrid-web `docs/specs/DESIGN_SYSTEM.md`, "Agents & Connections screen":
//  the name, mailbox and status, then who runs it (I run it / Astrid runs it / Off), one line for
//  the selected choice, and at most one button. iOS and Mac each had their own copy of this row.

import AstridCore
import SwiftUI

// MARK: - Words

enum AgentRowCopy {
    static var sectionTitle: String { ConnectionFlowCopy.text("agents") }

    /// The one line under the choice. An agent already on a webhook server says so.
    static func line(mode: AgentExecutionMode, agent: String) -> String {
        switch mode {
        case .api:
            return String(format: NSLocalizedString("settings.agents.api_description", comment: ""), Brand.appName)
        case .polling:
            // Ready is the board column's own word, so the sentence names what the person sees.
            return String(format: NSLocalizedString("settings.agents.polling_description", comment: ""), agent,
                          NSLocalizedString("board.status.ready", comment: ""))
        case .webhook:
            return NSLocalizedString("settings.agents.webhook_description", comment: "")
        case .off:
            return NSLocalizedString("settings.agents.off_description", comment: "")
        }
    }
}

// MARK: - The row

struct AgentRowSection: View {
    let row: AgentRuntimeRow
    let layout: AgentConnectionsLayout
    /// The first agent carries the section's title.
    let showsTitle: Bool
    @ObservedObject var model: AgentHubModel
    @ObservedObject var connections: ConnectionsModel
    /// Connect or Manage.
    let onOpen: () -> Void
    @ThemedPalette private var palette

    var body: some View {
        let mode = model.mode(for: row)
        let attached = layout.attached(to: row.id)
        let status = model.status(for: row, attached: attached, webhookActive: layout.webhookActive)
        let action = AgentRowAction.offered(ownership: mode.ownership, connected: status?.connected == true)

        Section {
            HStack(spacing: Theme.spacing12) {
                icon
                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    Text(row.label)
                    Text(ConnectionFlowCopy.address(row.identityMailbox(for: mode)))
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
                if let action {
                    Button(action.localizedLabel, action: onOpen)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("agentRow.\(row.id).action")
                }
            }

            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Picker(row.label, selection: Binding(
                    get: { mode.ownership },
                    set: { choice in
                        _Concurrency.Task {
                            let wrote = await model.select(choice, for: row)
                            // "I run it" goes straight to whose agent and the steps, as on web (ADEV-1382).
                            if wrote, choice == .user, model.mode(for: row) == .polling { onOpen() }
                        }
                    }
                )) {
                    ForEach(row.availableOwnerships) { choice in
                        Text(choice.localizedLabel).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.savingRowID != nil)
                .accessibilityIdentifier("agentRow.\(row.id).ownership")

                Text(AgentRowCopy.line(mode: mode, agent: row.label))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }

            // What Manage would hold, on the row while there is no Manage: the credential Astrid
            // still needs, and any connection that works as this agent, so it can be revoked.
            if action == nil {
                if mode == .api {
                    AgentCredentialEditor(row: row, model: model)
                }
                ConnectionRows(connections: attached, model: connections)
            }
        } header: {
            if showsTitle {
                Text(AgentRowCopy.sectionTitle)
            }
        }
        .opacity(mode == .off ? 0.65 : 1)
    }

    /// The Mac catalog does not carry every agent's mark, so the Mac row goes by name.
    @ViewBuilder private var icon: some View {
        #if os(iOS)
        if let asset = row.imageAsset, UIImage(named: asset) != nil {
            Image(asset)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .clipShape(Circle())
        } else {
            Image(systemName: row.fallbackSystemImage)
                .frame(width: 30, height: 30)
                .foregroundStyle(palette.accent)
        }
        #endif
    }
}

// MARK: - The credential behind "Astrid runs it"

/// The provider key, or Copilot's GitHub sign-in: on the row while it is missing, in Manage after.
struct AgentCredentialEditor: View {
    let row: AgentRuntimeRow
    @ObservedObject var model: AgentHubModel
    @Environment(\.openURL) private var openURL
    @ThemedPalette private var palette
    @State private var key = ""
    @State private var isReplacing = false

    var body: some View {
        if row.usesOAuth {
            copilot
        } else {
            providerKey
        }
    }

    // MARK: Provider key

    @ViewBuilder private var providerKey: some View {
        let status = model.keyStatuses[row.service]
        let hasKey = status?.hasKey == true
        let isBusy = model.keyOperationService == row.service

        if !hasKey || isReplacing {
            keyField(hasKey: hasKey)
            HStack {
                Button {
                    save()
                } label: {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(NSLocalizedString("actions.save", comment: ""), systemImage: "checkmark")
                    }
                }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)

                if hasKey {
                    Button(NSLocalizedString("actions.cancel", comment: "")) {
                        isReplacing = false
                        key = ""
                    }
                    .disabled(isBusy)
                }
            }
            .buttonStyle(.borderless)
        } else {
            HStack {
                let isBad = status?.isValid == false
                Image(systemName: isBad ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isBad ? palette.errorInk : palette.successInk)
                if let preview = status?.keyPreview {
                    Text(preview).font(.system(.caption, design: .monospaced))
                }
                Spacer()
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Button(NSLocalizedString("settings.agents.test_key", comment: "")) {
                        _Concurrency.Task { await model.testKey(for: row.service) }
                    }
                    Button(NSLocalizedString("actions.update", comment: "")) { isReplacing = true }
                    Button(NSLocalizedString("actions.delete", comment: ""), role: .destructive) {
                        _Concurrency.Task { await model.deleteKey(for: row.service) }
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

    private func keyField(hasKey: Bool) -> some View {
        let placeholder = hasKey
            ? NSLocalizedString("settings.agents.key_replace_placeholder", comment: "")
            : (AIService(rawValue: row.service)?.keyPlaceholder
                ?? NSLocalizedString("settings.agents.manage_key", comment: ""))
        // The prompt keeps the Mac's grouped form from drawing the placeholder as a label.
        let field = SecureField(text: $key, prompt: Text(verbatim: placeholder)) {
            Text(NSLocalizedString("settings.agents.manage_key", comment: ""))
        }
        .labelsHidden()
        .textContentType(.password)
        .autocorrectionDisabled()
        .accessibilityIdentifier("agentRow.\(row.id).key")
        #if os(macOS)
        return field.textFieldStyle(.roundedBorder)
        #else
        return field.textInputAutocapitalization(.never)
        #endif
    }

    private func save() {
        let typed = key
        _Concurrency.Task {
            await model.saveKey(typed, for: row.service)
            if model.actionErrorMessage == nil {
                key = ""
                isReplacing = false
            }
        }
    }

    // MARK: Copilot

    @ViewBuilder private var copilot: some View {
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
}

// MARK: - The guide

/// The full guide and the workflow skill, under the setup steps (they were the page's intro).
struct AgentGuideLinks: View {
    @Environment(\.openURL) private var openURL
    private var origin: String { Constants.API.baseURL }

    var body: some View {
        if let guide = AgentHubLinks.loopsGuide(origin: origin) {
            Button {
                openURL(guide)
            } label: {
                Label(NSLocalizedString("settings.agents.guide_link", comment: ""), systemImage: "book")
            }
        }
        if let download = AgentHubLinks.workflowDownload(origin: origin) {
            Button {
                openURL(download)
            } label: {
                Label(NSLocalizedString("settings.agents.download_skill", comment: ""), systemImage: "arrow.down.doc")
            }
        }
    }
}
