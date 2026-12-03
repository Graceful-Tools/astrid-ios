//  ProjectSources.swift
//  ADEV-542: connecting a project to an outside service, as astrid-web's `useProjectSources`,
//  `ConnectorPicker` and `JudgingSourcesRow` do (ADEV-475). What may be connected comes from
//  astrid-core: `projectSourceOffering` reads the server's `goalSignals` capability and
//  `projectSourceConnectFields` says what a service asks for. This file only arranges the answers
//  for a row and words a test result.
//
//  Jon, 2026-12-02: a feature that is turned off shows nothing to end users. So a project whose
//  connectors cannot be read (capability off, flag not granted, not an owner or admin) draws no
//  row at all, and a kind with nothing connected and nothing to offer is left out.

import AstridCore
import Foundation

enum ProjectSources {
    static let customService = "custom"

    /// The kinds of source, in the order web draws them.
    enum Kind: String, CaseIterable {
        case metric, experiment, estimator

        /// The heading over a kind's row (web `projectMode.connections.kind.*`).
        var titleKey: String { "list_settings.sources.kind.\(rawValue)" }
    }

    struct Service: Codable, Equatable, Identifiable {
        let key: String
        let name: String
        var id: String { key }
    }

    /// Which services a project may connect, by kind (core `SourcesOffering`).
    struct Offering: Decodable, Equatable {
        var metric: [Service] = []
        var experiment: [Service] = []
        var estimator: [Service] = []
        var customEndpoints = false

        func services(_ kind: Kind) -> [Service] {
            switch kind {
            case .metric: return metric
            case .experiment: return experiment
            case .estimator: return estimator
            }
        }
    }

    /// What connecting a service asks for (core `ConnectFields`).
    struct ConnectFields: Decodable, Equatable {
        var required: [String] = []
        var optional: [String] = []

        var asksForEndpoint: Bool { required.contains("endpointUrl") || optional.contains("endpointUrl") }
        var takesCredential: Bool { required.contains("credential") || optional.contains("credential") }
    }

    private struct OfferingRequest: Encodable {
        let kind = "projectSourceOffering"
        let signals: ServerCapabilities.GoalSignalsOffering
    }

    private struct FieldsRequest: Encodable {
        let kind = "projectSourceConnectFields"
        let serviceKey: String
    }

    /// Core's offering for this server. A core that refuses offers nothing.
    static func offering(_ signals: ServerCapabilities.GoalSignalsOffering) -> Offering {
        do {
            return try CoreRules.ask(OfferingRequest(signals: signals), as: Offering.self)
        } catch {
            AppLog.debug("⚠️ [ProjectSources] core projectSourceOffering failed: \(error)")
            return Offering()
        }
    }

    /// What connecting `serviceKey` asks for. A core that refuses asks for nothing.
    static func connectFields(serviceKey: String) -> ConnectFields {
        do {
            return try CoreRules.ask(FieldsRequest(serviceKey: serviceKey), as: ConnectFields.self)
        } catch {
            AppLog.debug("⚠️ [ProjectSources] core projectSourceConnectFields failed: \(error)")
            return ConnectFields()
        }
    }

    /// What a section's editor offers. Connected services carries core's operations
    /// (`connect`, `test`, `remove`). Core's `ideas` row names none, and web's "How ideas are
    /// judged" connects and removes, so that is what it offers wherever core offers the section.
    static func operations(for list: TaskList, section: String) -> [String] {
        let canEdit = ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId)
        let tab = ListSettingsLayout.tabs(for: list, canEditSettings: canEdit)
            .first { $0.id == ListSettingsLayout.TabId.projectAgents }
        guard let offered = tab?.sections.first(where: { $0.id == section }) else { return [] }
        let operations = offered.rows.first { $0.id == section }?.operations ?? []
        return section == "ideas" && operations.isEmpty ? ["connect", "remove"] : operations
    }

    /// One kind's row: what is connected, which services may still be connected, and whether a
    /// custom endpoint is offered (web offers one for metrics and experiments, never estimates).
    struct Choices: Equatable {
        let kind: Kind
        let connected: [ProjectConnector]
        let unconnected: [Service]
        let customOffered: Bool

        var isEmpty: Bool { connected.isEmpty && unconnected.isEmpty && !customOffered }
        var canAdd: Bool { !unconnected.isEmpty || customOffered }
    }

    static func choices(_ kind: Kind, connectors: [ProjectConnector], offering: Offering) -> Choices {
        let connected = connectors.filter { $0.kind == kind.rawValue }
        let taken = Set(connected.compactMap(\.serviceKey))
        return Choices(kind: kind,
                       connected: connected,
                       unconnected: offering.services(kind).filter { !taken.contains($0.key) },
                       customOffered: offering.customEndpoints && kind != .estimator)
    }

    /// The rows a section draws for `kinds`: none at all when the connectors could not be read
    /// (`connectors == nil`), and only the kinds with something to show.
    static func rows(_ kinds: [Kind], connectors: [ProjectConnector]?, offering: Offering) -> [Choices] {
        guard let connectors else { return [] }
        return kinds.map { choices($0, connectors: connectors, offering: offering) }.filter { !$0.isEmpty }
    }

    /// A connector's state line: "Working" or "Needs attention", and "key stored" when one is.
    static func stateLine(_ connector: ProjectConnector) -> String {
        let state = NSLocalizedString(connector.state == "ok" ? "list_settings.sources.state_ok"
                                                              : "list_settings.sources.state_error", comment: "")
        guard connector.hasCredential == true else { return state }
        return state + " · " + NSLocalizedString("list_settings.sources.credential_stored", comment: "")
    }

    /// What a test answered, in words (web `ConnectorPicker.report`). With a metric asked for, a
    /// reading is the success; an answer with no value is not.
    static func testLine(_ result: ConnectorTestResult?, askedForMetric: Bool) -> (ok: Bool, text: String) {
        guard let result, result.ok else {
            return (false, NSLocalizedString("list_settings.sources.test_failed", comment: ""))
        }
        guard askedForMetric else {
            return (true, NSLocalizedString("list_settings.sources.test_ok", comment: ""))
        }
        guard let value = readingText(result.reading?.value) else {
            return (false, NSLocalizedString("list_settings.sources.no_value", comment: ""))
        }
        let shown = [value, result.reading?.unit].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
        return (true, String(format: NSLocalizedString("list_settings.sources.reads", comment: "Reads {value}"), shown))
    }

    private static func readingText(_ value: JSONValue?) -> String? {
        switch value {
        case .number(let number)?:
            return number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        case .string(let text)? where !text.isEmpty: return text
        case .bool(let flag)?: return String(flag)
        default: return nil
        }
    }
}
