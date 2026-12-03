//  ProjectSourcesTests.swift
//  ADEV-542: connecting a project to an outside service on List Settings' Project & Agents tab
//  (iOS and Mac), as web's `ConnectorPicker` / `JudgingSourcesRow` do (ADEV-475). What may be
//  connected is astrid-core's `projectSourceOffering`; what a service asks for is its
//  `projectSourceConnectFields`. A feature that is off shows nothing (Jon, 2026-12-02).

import AstridCore
import XCTest
@testable import Astrid_App

final class ProjectSourcesTests: XCTestCase {

    private func signals(metric: [String] = [], experiment: [String] = [], estimators: [String] = [],
                         custom: Bool = false) -> ServerCapabilities.GoalSignalsOffering {
        var s = ServerCapabilities.GoalSignalsOffering()
        s.metricSources = metric.map { EstimatorChoice(key: $0, name: $0.capitalized) }
        s.experimentSources = experiment.map { EstimatorChoice(key: $0, name: $0.capitalized) }
        s.estimators = estimators.map { EstimatorChoice(key: $0, name: $0.capitalized) }
        s.customEndpoints = custom
        return s
    }

    private func connector(_ id: String, kind: String, service: String, state: String? = "ok",
                           key: Bool? = nil) -> ProjectConnector {
        ProjectConnector(id: id, name: service.capitalized, kind: kind, serviceKey: service,
                         state: state, hasCredential: key)
    }

    // MARK: - Core decides the offering

    func testCoreOffersTheServersServicesWithoutTheBuiltinEstimator_ADEV542() {
        let offering = ProjectSources.offering(signals(metric: ["posthog"], estimators: ["builtin", "linear"], custom: true))
        XCTAssertEqual(offering.metric.map(\.key), ["posthog"])
        XCTAssertEqual(offering.estimator.map(\.key), ["linear"])
        XCTAssertTrue(offering.customEndpoints)
    }

    func testAServerWithGoalSignalsOffOffersNothing_ADEV542() {
        XCTAssertEqual(ProjectSources.offering(ServerCapabilities.GoalSignalsOffering()), ProjectSources.Offering())
    }

    func testTheCapabilitiesDecodeTheSourcesAndCustomEndpoints_ADEV542() throws {
        let json = #"{"metricSources":[{"key":"posthog","name":"PostHog"}],"experimentSources":[],"estimators":[],"customEndpoints":true}"#
        let decoded = try JSONDecoder().decode(ServerCapabilities.GoalSignalsOffering.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.metricSources.map(\.key), ["posthog"])
        XCTAssertTrue(decoded.customEndpoints)
    }

    func testACustomEndpointAsksForItsURLAndMayTakeAKey_ADEV542() {
        let custom = ProjectSources.connectFields(serviceKey: "custom")
        XCTAssertTrue(custom.asksForEndpoint)
        XCTAssertTrue(custom.takesCredential)
        let registry = ProjectSources.connectFields(serviceKey: "posthog")
        XCTAssertFalse(registry.asksForEndpoint)
        XCTAssertFalse(registry.takesCredential)
    }

    // MARK: - What a row offers

    func testAConnectedServiceIsNotOfferedAgain_ADEV542() {
        let offering = ProjectSources.offering(signals(metric: ["posthog", "stripe"], custom: true))
        let row = ProjectSources.choices(.metric, connectors: [connector("c1", kind: "metric", service: "posthog")],
                                         offering: offering)
        XCTAssertEqual(row.connected.map(\.id), ["c1"])
        XCTAssertEqual(row.unconnected.map(\.key), ["stripe"])
        XCTAssertTrue(row.customOffered)
    }

    func testEstimatesNeverOfferACustomEndpoint_ADEV542() {
        let offering = ProjectSources.offering(signals(estimators: ["linear"], custom: true))
        XCTAssertFalse(ProjectSources.choices(.estimator, connectors: [], offering: offering).customOffered)
        XCTAssertTrue(ProjectSources.choices(.experiment, connectors: [], offering: offering).customOffered)
    }

    /// Jon, 2026-12-02: "Don't show to end users if turned off."
    func testRefusedConnectorsDrawNoRowsAtAll_ADEV542() {
        let offering = ProjectSources.offering(signals(metric: ["posthog"], custom: true))
        XCTAssertEqual(ProjectSources.rows([.metric], connectors: nil, offering: offering), [])
    }

    func testAKindWithNothingConnectedAndNothingOfferedIsLeftOut_ADEV542() {
        let offering = ProjectSources.offering(signals(experiment: ["growthbook"]))
        let rows = ProjectSources.rows([.experiment, .estimator], connectors: [], offering: offering)
        XCTAssertEqual(rows.map(\.kind), [.experiment])
    }

    // MARK: - Words

    func testAConnectorSaysWhetherItWorksAndWhetherAKeyIsStored_ADEV542() {
        let ok = NSLocalizedString("list_settings.sources.state_ok", comment: "")
        let attention = NSLocalizedString("list_settings.sources.state_error", comment: "")
        let stored = NSLocalizedString("list_settings.sources.credential_stored", comment: "")
        XCTAssertNotEqual(ok, "list_settings.sources.state_ok", "the key must be localized")
        XCTAssertEqual(ProjectSources.stateLine(connector("c", kind: "metric", service: "s")), ok)
        XCTAssertEqual(ProjectSources.stateLine(connector("c", kind: "metric", service: "s", state: "error", key: true)),
                       "\(attention) · \(stored)")
    }

    func testATestReadingIsShownWithItsUnit_ADEV542() {
        let result = ConnectorTestResult(ok: true, reading: .init(value: .number(42), unit: "users"))
        let line = ProjectSources.testLine(result, askedForMetric: true)
        XCTAssertTrue(line.ok)
        XCTAssertEqual(line.text, String(format: NSLocalizedString("list_settings.sources.reads", comment: ""), "42 users"))
    }

    func testAnAnswerWithNoValueForTheMetricIsNotASuccess_ADEV542() {
        let line = ProjectSources.testLine(ConnectorTestResult(ok: true, reading: nil), askedForMetric: true)
        XCTAssertFalse(line.ok)
        XCTAssertEqual(line.text, NSLocalizedString("list_settings.sources.no_value", comment: ""))
    }

    func testAFailedTestSaysSo_ADEV542() {
        XCTAssertFalse(ProjectSources.testLine(ConnectorTestResult(ok: false, reading: nil), askedForMetric: false).ok)
        XCTAssertFalse(ProjectSources.testLine(nil, askedForMetric: true).ok)
        XCTAssertTrue(ProjectSources.testLine(ConnectorTestResult(ok: true, reading: nil), askedForMetric: false).ok)
    }

    // MARK: - Core's layout

    func testCoreOffersConnectedServicesAndIdeasOnlyInAProject_ADEV542() {
        var list = TestHelpers.createTestList()
        list.projectId = "p1"
        let sections = ListSettingsLayout.tabs(for: list, canEditSettings: true)
            .first { $0.id == ListSettingsLayout.TabId.projectAgents }?.sectionIds ?? []
        XCTAssertTrue(sections.contains("connectedServices"))
        XCTAssertTrue(sections.contains("ideas"))
        XCTAssertEqual(ListSettingsLayout.operations(for: list, canEditSettings: true, section: "connectedServices"),
                       ["connect", "test", "remove"])
        let alone = ListSettingsLayout.tabs(for: TestHelpers.createTestList(), canEditSettings: true)
            .first { $0.id == ListSettingsLayout.TabId.projectAgents }?.sectionIds ?? []
        XCTAssertFalse(alone.contains("connectedServices"))
    }
}
