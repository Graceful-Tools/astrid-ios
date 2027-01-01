//  OwnAgentViews.swift
//  An agent of your own, "Jon's Claude" (ADEV-1382): choosing it beside the shared one, and putting
//  it on a list with who may give it work there.
//
//  Written once for iOS and the Mac, like the hub screens (AITD-405), in web's order and words
//  (astrid-web `ConnectionFlows.tsx`, `MyListAgents.tsx`). The rules and the words are astrid-core's;
//  `CustomAgentsModel` makes the changes.

import SwiftUI

// MARK: - Whose agent runs it

/// What "I run it" asks someone with no agent of their own: one that is just theirs, or the one
/// everybody shares. Choosing theirs makes it, and the setup steps follow either way.
struct OwnAgentChoice: View {
    let row: AgentRuntimeRow
    let kind: String
    @ObservedObject var model: CustomAgentsModel
    let onShared: () -> Void
    @ThemedPalette private var palette

    var body: some View {
        Section {
            choice(title: NSLocalizedString("agents.personal.setup.mine", comment: ""),
                   description: NSLocalizedString("agents.personal.setup.mine_hint", comment: ""),
                   systemImage: "person", id: "ownAgent.mine") {
                _Concurrency.Task { await model.useOwn(kind: kind) }
            }
            choice(title: String(format: NSLocalizedString("agents.personal.setup.shared", comment: ""), row.label),
                   description: String(format: NSLocalizedString("agents.personal.setup.shared_hint", comment: ""),
                                       row.label, ConnectionFlowCopy.address(row.pollMailbox)),
                   systemImage: "person.2", id: "ownAgent.shared", action: onShared)
            if model.isRegistering { ProgressView().controlSize(.small) }
            if let message = model.errorMessage {
                Text(message).font(Theme.Typography.caption1()).foregroundStyle(palette.errorInk)
            }
        }
        .disabled(model.isRegistering)
    }

    private func choice(title: String, description: String, systemImage: String, id: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                FlowChoiceLabel(title: title, description: description)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(palette.accent)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Your agents on a list

/// "Your agents" in the Members settings of a list or a project, for anyone who can change its tasks: add or remove each
/// of your own, and say who may give it work there. Nothing is drawn for someone with none.
struct YourAgentsSection: View {
    let subject: SettingsSubject
    @ObservedObject var model: CustomAgentsModel
    /// An agent of theirs joined or left, so the roster on screen is behind.
    let onChange: (CustomAgent) -> Void
    @ThemedPalette private var palette

    private var title: String? { subject.titleKey(ofPart: ListSettingsLayout.PartId.ownAgents).map { NSLocalizedString($0, comment: "") } }

    var body: some View {
        if !model.agents.isEmpty, let title {
            #if os(macOS)
            MacSettingsCard(systemImage: "person", title: title) { rows }
            #else
            Section(title) { rows }
            #endif
        }
    }

    @ViewBuilder private var rows: some View {
        ForEach(model.agents) { agent in
            let seat = (subject.settingsFor == .project ? agent.projects : agent.lists)?.first { $0.id == subject.id }
            HStack(spacing: Theme.spacing12) {
                CustomAgentAvatar(agent: agent)
                Text(agent.shownName)
                Spacer(minLength: 0)
                Button(NSLocalizedString(seat == nil ? "lists.add_ai_agent" : "lists.remove_ai_agent", comment: "")) {
                    _Concurrency.Task {
                        if await model.setSeat(agent, in: subject, seated: seat == nil) { onChange(agent) }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("yourAgents.\(agent.id).\(seat == nil ? "add" : "remove")")
            }
            if let seat { workFrom(seat, of: agent) }
        }
        .disabled(model.changingSeat != nil)
        if let message = model.errorMessage {
            Text(message).font(Theme.Typography.caption1()).foregroundStyle(palette.errorInk)
        }
    }

    @ViewBuilder private func workFrom(_ seat: CustomAgent.Seat, of agent: CustomAgent) -> some View {
        if let setting = AgentWorkFrom.setting(chosen: seat.workFrom, scope: subject.settingsFor) {
            Picker(NSLocalizedString(setting.titleKey, comment: ""), selection: Binding(
                get: { setting.selected ?? "" },
                set: { choice in
                    _Concurrency.Task { await model.setWorkFrom(choice, for: agent.id, on: seat.id, scope: subject.settingsFor) }
                }
            )) {
                ForEach(setting.choices) { choice in
                    Text(NSLocalizedString(choice.titleKey, comment: "")).tag(choice.value)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("yourAgents.\(agent.id).workFrom")
        }
    }
}

extension View {
    /// Reads the person's own agents for `YourAgentsSection`, where this server has them and this
    /// list takes them. On the screen, not the section, which draws nothing until they are known.
    func loadsOwnAgents(_ model: CustomAgentsModel, for subject: SettingsSubject) -> some View {
        modifier(LoadsOwnAgents(model: model, subject: subject))
    }
}

private struct LoadsOwnAgents: ViewModifier {
    let model: CustomAgentsModel
    let subject: SettingsSubject
    @StateObject private var capabilities = ServerCapabilityService.shared

    func body(content: Content) -> some View {
        let takesThem = capabilities.capabilities.integrations.customAgents
            && subject.canAddOwnAgent
        content.task(id: takesThem) {
            if takesThem { await model.load() }
        }
    }
}
