//  AgentHubView.swift
//  The iOS Agents & Connections screen (AITD-297; one screen since ADEV-442) — native equivalent
//  of astrid-web's Agents & Connections page. Each connection is drawn once: on the agent row it
//  works as, under "Can access Astrid", or under "Astrid can access" (core decides which), and
//  each agent says Connected or Not connected by core's rule.
//
//  The agent rows are `AgentRowSection`, the ones the Mac draws too (ADEV-1222). State and every
//  rule live in `AgentHubModel` (shared with Mac); this file is layout.

import AstridCore
import SwiftUI

struct AgentHubView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AgentHubModel()
    @StateObject private var capabilities = ServerCapabilityService.shared
    @StateObject private var connections = ConnectionsModel()
    /// Connect / Manage on an agent row, or Add on a section (ADEV-467).
    @State private var flow: ConnectionFlow?

    var body: some View {
        let layout = connections.layout
        Form {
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
                    AgentRowSection(row: row, layout: layout, showsTitle: row.id == model.rows.first?.id,
                                    model: model, connections: connections) {
                        flow = .connectAgent(rowID: row.id)
                    }
                }

                if capabilities.capabilities.integrations.customAgents {
                    customAgentsSection(layout: layout)
                }
                MessagesRunnerSection(model: model)
                if !model.ownComputerAnswersMessages {
                    assistantModelSection
                }

                AgentConnectionsSections(layout: layout, model: connections) { inbound in
                    flow = .add(inbound: inbound)
                }
                GitHubConnectionSection()
            }
        }
        .scrollContentBackground(.hidden)
        .themedBackgroundPrimary()
        .navigationTitle(AgentConnectionsCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .task { await connections.load() }
        .refreshable {
            async let agents: Void = model.load()
            async let list: Void = connections.load()
            _ = await (agents, list)
        }
        .connectionActions(connections, isActive: flow == nil)
        .sheet(item: $flow) { flow in
            ConnectionFlowSheet(flow: flow, hub: model, connections: connections)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !model.isLoading else { return }
            _Concurrency.Task { await model.refreshCopilotStatus() }
        }
    }

    // MARK: - Sections

    private func customAgentsSection(layout: AgentConnectionsLayout) -> some View {
        Section {
            NavigationLink(destination: CustomAgentsScreen()) {
                HStack(spacing: Theme.spacing12) {
                    rowIcon("ai-openclaw")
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

    /// The artwork is hundreds of points wide, so a row must always size it (ADEV-1320).
    private func rowIcon(_ asset: String) -> some View {
        Image(asset)
            .resizable()
            .scaledToFit()
            .frame(width: 30, height: 30)
            .clipShape(Circle())
    }

    private var assistantModelSection: some View {
        Section {
            NavigationLink(destination: DefaultAgentPickerView()) {
                Label {
                    Text(String(format: NSLocalizedString("settings.agents.model.title", comment: ""), Brand.appName))
                } icon: {
                    if let character = Brand.characterImage {
                        rowIcon(character)
                    } else {
                        Image(systemName: "sparkles")
                    }
                }
            }
        } footer: {
            Text(String(format: NSLocalizedString("settings.agents.model.description", comment: ""), Brand.appName))
        }
    }
}

#Preview {
    NavigationStack {
        AgentHubView()
    }
}
