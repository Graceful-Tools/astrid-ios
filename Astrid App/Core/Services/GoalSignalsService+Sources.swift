//  GoalSignalsService+Sources.swift
//  ADEV-542: connecting a project to an outside service — the connector writes List Settings'
//  Connected services, How ideas are judged and a goal's "Read it from" make (web
//  `useProjectSources`). Only this service calls the API client for them (ASTRID.md §0 rule 1).

import AstridCore
import Foundation

/// What testing a connector answered (`POST …/connectors/{id}/test`). A failed test is a 200 with
/// `ok: false`, not an error.
nonisolated struct ConnectorTestResult: Codable, Equatable, Sendable {
    struct Reading: Codable, Equatable, Sendable {
        var value: JSONValue?
        var unit: String?
    }
    let ok: Bool
    var reading: Reading?
}

/// Connecting a service: its kind, which service, and for a custom endpoint its URL and key.
nonisolated struct ConnectorCreateRequest: Encodable, Equatable, Sendable {
    let kind: String
    let serviceKey: String
    var endpointUrl: String?
    var credential: String?
}

extension GoalSignalsService {
    /// All of the project's connectors, or nil when they cannot be read (the capability is off,
    /// the flag is not granted, or this person is not an owner or admin) — then nothing is drawn.
    func projectConnectors(projectId: String) async -> [ProjectConnector]? {
        try? await AstridAPIClient.shared.getProjectConnectors(projectId: projectId)
    }

    /// Connect the project to a service; nil when the server refused.
    func connectProjectSource(projectId: String, request: ConnectorCreateRequest) async -> ProjectConnector? {
        do {
            return try await AstridAPIClient.shared.createProjectConnector(projectId: projectId, body: request)
        } catch {
            AppLog.debug("❌ [GoalSignals] connect source failed: \((error as NSError).localizedDescription)")
            return nil
        }
    }

    /// Test a connector, for `metricKey` when given; nil when the request itself failed.
    func testProjectSource(projectId: String, connectorId: String, metricKey: String?) async -> ConnectorTestResult? {
        do {
            return try await AstridAPIClient.shared.testProjectConnector(projectId: projectId, connectorId: connectorId,
                                                                         metricKey: metricKey)
        } catch {
            AppLog.debug("❌ [GoalSignals] test source failed: \((error as NSError).localizedDescription)")
            return nil
        }
    }

    /// Remove a connector.
    func removeProjectSource(projectId: String, connectorId: String) async -> Bool {
        do {
            try await AstridAPIClient.shared.deleteProjectConnector(projectId: projectId, connectorId: connectorId)
            return true
        } catch {
            AppLog.debug("❌ [GoalSignals] remove source failed: \((error as NSError).localizedDescription)")
            return false
        }
    }

}
