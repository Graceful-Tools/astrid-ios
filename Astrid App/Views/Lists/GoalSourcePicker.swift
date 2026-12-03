//  GoalSourcePicker.swift
//  ADEV-542: "Read it from" under a goal or a metric guardrail — web's `ConnectorPicker`
//  (ADEV-475). It lists the project's metric connectors, then the services the server offers that
//  are not connected yet, then a custom endpoint. Picking a service connects it on the spot and
//  chooses it; a custom endpoint opens its URL and key in the row. Test asks the chosen connector
//  for the metric and says what it read. Offers come from core (`ProjectSources`); writes go
//  through `GoalSignalsService`. When the connectors cannot be read and none is stored, it draws
//  nothing (Jon, 2026-12-02).

import SwiftUI

struct GoalSourcePicker: View {
    @Binding var source: MetricSource
    /// The project's connectors, shared with the editor so a new one shows in every row.
    @Binding var connectors: [ProjectConnector]?
    let projectId: String?

    @ObservedObject private var capabilities = ServerCapabilityService.shared
    @ThemedPalette private var palette

    @State private var busy = false
    @State private var custom = false
    @State private var endpointUrl = ""
    @State private var credential = ""
    @State private var status: (ok: Bool, text: String)?

    private static let servicePrefix = "s:"

    private var choices: ProjectSources.Choices? {
        guard let connectors else { return nil }
        return ProjectSources.choices(.metric, connectors: connectors,
                                      offering: ProjectSources.offering(capabilities.capabilities.goalSignals))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack {
                if let choices, !choices.isEmpty {
                    picker(choices)
                }
                if choices?.connected.isEmpty == false || !source.connectorId.isEmpty {
                    TextField(NSLocalizedString("project_goals.metric.key", comment: ""), text: $source.metricKey)
                }
            }
            if custom { customFields }
            if projectId != nil, !source.connectorId.isEmpty, !custom {
                Button(NSLocalizedString("list_settings.sources.test", comment: "")) { test() }
                    .buttonStyle(.borderless)
                    .disabled(busy || source.metricKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let status {
                Text(status.text)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(status.ok ? palette.textSecondary : palette.errorInk)
            }
        }
    }

    private func picker(_ choices: ProjectSources.Choices) -> some View {
        Picker(NSLocalizedString("project_goals.metric.source", comment: ""), selection: Binding(
            get: { custom ? ProjectSources.customService : source.connectorId },
            set: { choose($0) })) {
            Text(NSLocalizedString("project_goals.metric.no_source", comment: "")).tag("")
            ForEach(choices.connected) { Text($0.name).tag($0.id) }
            // A stored connector this list does not name still shows as chosen.
            if !source.connectorId.isEmpty, !choices.connected.contains(where: { $0.id == source.connectorId }) {
                Text(source.connectorId).tag(source.connectorId)
            }
            ForEach(choices.unconnected) { Text($0.name).tag(Self.servicePrefix + $0.key) }
            if choices.customOffered {
                Text(NSLocalizedString("list_settings.sources.custom", comment: "")).tag(ProjectSources.customService)
            }
        }
        .pickerStyle(.menu)
        .disabled(busy)
    }

    /// A custom endpoint's URL and key (web `ConnectFields`). The key is never shown again.
    private var customFields: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            TextField(NSLocalizedString("list_settings.sources.endpoint", comment: ""), text: $endpointUrl)
                .autocorrectionDisabled()
                #if os(iOS)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
            SecureField(NSLocalizedString("list_settings.sources.credential", comment: ""), text: $credential)
            Button(NSLocalizedString("list_settings.sources.connect", comment: "")) {
                connect(serviceKey: ProjectSources.customService,
                        endpointUrl: endpointUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                        credential: credential.isEmpty ? nil : credential)
            }
            .buttonStyle(.borderless)
            .disabled(busy || endpointUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func choose(_ tag: String) {
        status = nil
        if tag == ProjectSources.customService {
            endpointUrl = ""
            credential = ""
            custom = true
            return
        }
        custom = false
        if tag.hasPrefix(Self.servicePrefix) {
            connect(serviceKey: String(tag.dropFirst(Self.servicePrefix.count)))
        } else {
            source.connectorId = tag
        }
    }

    private func connect(serviceKey: String, endpointUrl: String? = nil, credential: String? = nil) {
        guard let projectId else { return }
        busy = true
        _Concurrency.Task {
            let request = ConnectorCreateRequest(kind: ProjectSources.Kind.metric.rawValue, serviceKey: serviceKey,
                                                 endpointUrl: endpointUrl, credential: credential)
            let created = await GoalSignalsService.shared.connectProjectSource(projectId: projectId, request: request)
            busy = false
            guard let created else {
                status = (false, NSLocalizedString("list_settings.sources.connect_failed", comment: ""))
                return
            }
            custom = false
            self.credential = ""
            connectors = (connectors ?? []) + [created]
            source.connectorId = created.id
        }
    }

    private func test() {
        guard let projectId else { return }
        let key = source.metricKey.trimmingCharacters(in: .whitespaces)
        busy = true
        _Concurrency.Task {
            let result = await GoalSignalsService.shared.testProjectSource(projectId: projectId,
                                                                           connectorId: source.connectorId, metricKey: key)
            busy = false
            status = ProjectSources.testLine(result, askedForMetric: true)
        }
    }
}
