//  ProjectSourcesEditor.swift
//  ADEV-542: List Settings' Connected services and How ideas are judged sections, shared by iOS's
//  `ListProjectAgentsTab` and the Mac's `MacListProjectAgentsTab` — web's `JudgingSourcesRow`
//  and the connect half of `ConnectorPicker` (ADEV-475). One row per kind of source: what is
//  connected (its state, whether a key is stored, Test, Remove) and a menu to connect a service the
//  server offers, or a custom endpoint with its URL and key. What is offered is core's
//  `projectSourceOffering` (`ProjectSources`); every write goes through `GoalSignalsService`.
//
//  Nothing is drawn when the project's connectors cannot be read, or nothing is connected or
//  offered: a feature that is off shows nothing (Jon, 2026-12-02).

import SwiftUI

struct ProjectSourcesEditor<Container: View>: View {
    let projectId: String
    let kinds: [ProjectSources.Kind]
    /// Core's operations for the section: `connect`, `test`, `remove`.
    let operations: [String]
    /// Wraps the editor in the platform's own section or card.
    let container: (AnyView) -> Container

    @ObservedObject private var capabilities = ServerCapabilityService.shared
    @ThemedPalette private var palette

    @State private var connectors: [ProjectConnector]?
    @State private var busy = false
    @State private var failed = false
    @State private var customKind: ProjectSources.Kind?
    @State private var endpointUrl = ""
    @State private var credential = ""
    @State private var tested: [String: (ok: Bool, text: String)] = [:]

    private var rows: [ProjectSources.Choices] {
        ProjectSources.rows(kinds, connectors: connectors,
                            offering: ProjectSources.offering(capabilities.capabilities.goalSignals))
    }

    var body: some View {
        Group {
            if !operations.isEmpty, !rows.isEmpty {
                container(AnyView(content))
            }
        }
        .task(id: projectId) {
            connectors = await GoalSignalsService.shared.projectConnectors(projectId: projectId)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            ForEach(rows, id: \.kind) { row in
                kindRow(row)
            }
            if failed {
                Text(NSLocalizedString("list_settings.sources.connect_failed", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.errorInk)
            }
        }
        .accessibilityIdentifier("listSettings.sources")
    }

    private func kindRow(_ row: ProjectSources.Choices) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text(NSLocalizedString(row.kind.titleKey, comment: ""))
                .font(Theme.Typography.caption1())
                .foregroundColor(palette.textSecondary)
            ForEach(row.connected) { connector in
                connectorRow(connector)
            }
            if operations.contains("connect"), row.canAdd {
                addMenu(row)
            }
            if customKind == row.kind {
                customFields(row.kind)
            }
        }
    }

    private func connectorRow(_ connector: ProjectConnector) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            HStack(spacing: Theme.spacing8) {
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(connector.name)
                        .foregroundColor(palette.textPrimary)
                    Text(ProjectSources.stateLine(connector))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)
                }
                Spacer()
                if operations.contains("test") {
                    Button(NSLocalizedString("list_settings.sources.test", comment: "")) { test(connector) }
                        .buttonStyle(.borderless)
                        .disabled(busy)
                }
                if operations.contains("remove") {
                    Button(role: .destructive) { remove(connector) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(NSLocalizedString("list_settings.sources.remove", comment: ""))
                    .disabled(busy)
                }
            }
            if let status = tested[connector.id] {
                Text(status.text)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(status.ok ? palette.textSecondary : palette.errorInk)
            }
        }
    }

    private func addMenu(_ row: ProjectSources.Choices) -> some View {
        Menu {
            ForEach(row.unconnected) { service in
                Button(service.name) { connect(row.kind, serviceKey: service.key) }
            }
            if row.customOffered {
                Button(NSLocalizedString("list_settings.sources.custom", comment: "")) {
                    endpointUrl = ""
                    credential = ""
                    customKind = row.kind
                }
            }
        } label: {
            Label(NSLocalizedString("list_settings.sources.service", comment: ""), systemImage: "plus")
        }
        .disabled(busy)
        .accessibilityIdentifier("listSettings.sources.add.\(row.kind.rawValue)")
    }

    /// A custom endpoint's URL and key, opened in the row (web `ConnectFields`). The key is sent
    /// once and never shown again.
    private func customFields(_ kind: ProjectSources.Kind) -> some View {
        let fields = ProjectSources.connectFields(serviceKey: ProjectSources.customService)
        return VStack(alignment: .leading, spacing: Theme.spacing8) {
            if fields.asksForEndpoint {
                TextField(NSLocalizedString("list_settings.sources.endpoint", comment: ""), text: $endpointUrl)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
            }
            if fields.takesCredential {
                SecureField(NSLocalizedString("list_settings.sources.credential", comment: ""), text: $credential)
            }
            Button(NSLocalizedString("list_settings.sources.connect", comment: "")) {
                connect(kind, serviceKey: ProjectSources.customService,
                        endpointUrl: endpointUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                        credential: credential.isEmpty ? nil : credential)
            }
            .disabled(busy || (fields.asksForEndpoint && endpointUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }

    // MARK: - Writes

    private func connect(_ kind: ProjectSources.Kind, serviceKey: String, endpointUrl: String? = nil, credential: String? = nil) {
        busy = true
        failed = false
        _Concurrency.Task {
            let request = ConnectorCreateRequest(kind: kind.rawValue, serviceKey: serviceKey,
                                                 endpointUrl: endpointUrl, credential: credential)
            let created = await GoalSignalsService.shared.connectProjectSource(projectId: projectId, request: request)
            busy = false
            guard let created else {
                failed = true
                return
            }
            customKind = nil
            self.credential = ""
            connectors = (connectors ?? []) + [created]
        }
    }

    private func test(_ connector: ProjectConnector) {
        busy = true
        _Concurrency.Task {
            let result = await GoalSignalsService.shared.testProjectSource(projectId: projectId, connectorId: connector.id,
                                                                           metricKey: nil)
            busy = false
            tested[connector.id] = ProjectSources.testLine(result, askedForMetric: false)
        }
    }

    private func remove(_ connector: ProjectConnector) {
        busy = true
        failed = false
        _Concurrency.Task {
            let removed = await GoalSignalsService.shared.removeProjectSource(projectId: projectId, connectorId: connector.id)
            busy = false
            if removed {
                connectors?.removeAll { $0.id == connector.id }
                tested[connector.id] = nil
            } else {
                failed = true
            }
        }
    }
}
