//  OwnAgentViews.swift
//  An agent of your own, "Jon's Claude" (ADEV-1382): choosing it beside the shared one, the lists it
//  is on with who may give it work there, and its credentials, shown once.
//
//  Written once for iOS and the Mac, like the hub screens that draw it (AITD-405). The rules and the
//  words are astrid-core's; `CustomAgentsModel` makes the changes.

import SwiftUI

// MARK: - Whose agent runs it

/// What "I run it" asks first: the agent everyone here shares, or one that is just yours. Choosing
/// yours makes it, so the setup steps follow at once.
struct OwnAgentChoice: View {
    let kind: String
    @ObservedObject var model: CustomAgentsModel
    @Binding var justMine: Bool

    var body: some View {
        Section {
            choice("agents.personal.shared", isSelected: !justMine) { justMine = false }
            choice("agents.personal.just_mine", isSelected: justMine) {
                _Concurrency.Task {
                    if await model.useOwn(kind: kind) != nil { justMine = true }
                }
            }
            .disabled(model.isRegistering || model.isLoading)
            if model.isRegistering { ProgressView().controlSize(.small) }
            if let message = model.errorMessage {
                Text(message).font(Theme.Typography.caption1()).foregroundStyle(Theme.errorInk)
            }
        }
    }

    private func choice(_ key: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                FlowChoiceLabel(title: NSLocalizedString(key, comment: ""),
                                description: NSLocalizedString("\(key)_note", comment: ""))
                Spacer()
                if isSelected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(key)
    }
}

// MARK: - Where it works, and for whom

/// The rows for one of your agents: each list it is on with who may give it work there, then the
/// lists you can still add it to. Nothing is drawn for a server that does not say which lists.
struct OwnAgentListRows: View {
    let agent: CustomAgent
    @ObservedObject var model: CustomAgentsModel
    @ObservedObject private var listService = ListService.shared

    var body: some View {
        if let seats = agent.lists {
            if let title = AgentWorkFrom.setting(chosen: nil)?.titleKey, !seats.isEmpty {
                Text(NSLocalizedString(title, comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(.secondary)
            }
            ForEach(seats) { seat in workFromPicker(seat) }
            addMenu(besides: seats)
        }
    }

    @ViewBuilder private func workFromPicker(_ seat: CustomAgent.Seat) -> some View {
        if let setting = AgentWorkFrom.setting(chosen: seat.workFrom) {
            Picker(seat.name, selection: Binding(
                get: { setting.selected ?? "" },
                set: { choice in
                    _Concurrency.Task { await model.setWorkFrom(choice, for: agent.id, on: seat.id) }
                }
            )) {
                ForEach(setting.choices) { choice in
                    Text(NSLocalizedString(choice.titleKey, comment: "")).tag(choice.value)
                }
            }
            .pickerStyle(.menu)
            .disabled(model.changingSeat != nil)
        }
    }

    @ViewBuilder private func addMenu(besides seats: [CustomAgent.Seat]) -> some View {
        let taken = Set(seats.map(\.id))
        let userId = AuthManager.shared.userId
        let open = listService.lists.filter {
            !taken.contains($0.id) && ListPermissions.canAddOwnAgent(to: $0, userId: userId)
        }
        if !open.isEmpty {
            Menu {
                ForEach(open) { list in
                    Button(list.name) { _Concurrency.Task { await model.add(agent, toList: list.id) } }
                }
            } label: {
                Label(NSLocalizedString("agents.personal.add_to_list", comment: ""), systemImage: "plus")
            }
            .disabled(model.changingSeat != nil)
        }
    }
}

// MARK: - Credentials (shown once)

/// The sections with a new agent's credentials. The server never shows the secret again.
struct AgentCredentialSections: View {
    let result: CustomAgentRegistrationResult
    @ThemedPalette private var palette
    @State private var copiedField: String?

    var body: some View {
        Section {
            Label(NSLocalizedString("settings.openclaw.credentials_warning", comment: ""), systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Typography.body())
                .foregroundColor(.orange)
        }
        Section {
            row(NSLocalizedString("settings.openclaw.credential.email", comment: ""), result.agent.email, "email")
            row(NSLocalizedString("settings.openclaw.credential.client_id", comment: ""), result.oauth.clientId, "clientId")
            row(NSLocalizedString("settings.openclaw.credential.client_secret", comment: ""), result.oauth.clientSecret, "clientSecret", isSecret: true)
            row(NSLocalizedString("settings.openclaw.credential.token_endpoint", comment: ""), result.config.tokenEndpoint, "tokenEndpoint")
            row(NSLocalizedString("settings.openclaw.credential.api_base", comment: ""), result.config.apiBase, "apiBase")
            row(NSLocalizedString("settings.openclaw.credential.sse_endpoint", comment: ""), result.config.sseEndpoint, "sseEndpoint")
        }
    }

    private func row(_ label: String, _ value: String, _ fieldId: String, isSecret: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text(label)
                .font(Theme.Typography.caption2())
                .foregroundColor(palette.textSecondary)
            HStack {
                Text(value)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(isSecret ? .orange : palette.textPrimary)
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
