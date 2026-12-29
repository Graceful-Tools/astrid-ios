//  MacAgentRowTests.swift
//  ADEV-1222: the agent rows as the Mac's Settings window draws them, off screen, so the page can
//  be looked at (the attached picture) without an unlocked screen. `MacAgentHubUITests` drives it.

#if os(macOS)
import AppKit
import AstridCore
import SwiftUI
import XCTest
@testable import Astrid_Mac

@MainActor
final class MacAgentRowTests: XCTestCase {

    /// One row per state: I run it, Astrid runs it with no key, Off.
    func testADEV1222_eachRowHasTheThreeWayChoiceInsideTheWindow() throws {
        let model = AgentHubModel()
        let rows = Array(model.rows.prefix(3))
        XCTAssertEqual(rows.count, 3)
        for (row, mode) in zip(rows, [AgentExecutionMode.polling, .api, .off]) { model.modes[row.modeMailbox] = mode }
        let connections = ConnectionsModel()
        let size = MacSettingsLayout.windowSize
        let page = Form {
            ForEach(rows) { row in
                AgentRowSection(row: row, layout: connections.layout, showsTitle: row.id == rows.first?.id,
                                model: model, connections: connections) {}
            }
        }
        .formStyle(.grouped).macThemedSurface()
        .frame(width: size.width, height: size.height)

        let host = NSHostingView(rootView: page)
        let window = offScreen(host, size: size)
        defer { window.close() }
        settle(host)
        try attachPicture(of: host, name: "mac-agent-rows")

        let choices = descendants(of: host).compactMap { $0 as? NSSegmentedControl }
        XCTAssertEqual(choices.map(\.segmentCount), [3, 3, 3], "one three-way choice per agent")
        for choice in choices {
            let frame = choice.convert(choice.bounds, to: host)
            XCTAssertTrue(host.bounds.minX <= frame.minX && frame.maxX <= host.bounds.maxX, "\(frame) runs out of the window")
        }
    }

    /// "I run it" with GitHub Copilot picked. The attached picture shows its own first step.
    func testADEV1437_copilotCanBeChosenForMessages() throws {
        let model = AgentHubModel(service: UnreachableAgentHub())
        model.modes = [AgentHubModel.messagesMailbox: .polling]
        let size = MacSettingsLayout.windowSize
        let host = NSHostingView(rootView: Form { MessagesRunnerSection(model: model) }
            .formStyle(.grouped).macThemedSurface()
            .frame(width: size.width, height: size.height))
        let window = offScreen(host, size: size)
        defer { window.close() }
        settle(host)

        let copilot = try XCTUnwrap(MessagesAgent.all.firstIndex { $0.harness == "copilot" })
        func agents() -> NSSegmentedControl? {
            descendants(of: host).compactMap { $0 as? NSSegmentedControl }
                .first { $0.segmentCount > copilot && $0.label(forSegment: copilot) == "GitHub Copilot" }
        }
        let choice = try XCTUnwrap(agents(), "nothing asks which agent")
        choice.selectedSegment = copilot
        XCTAssertTrue(choice.sendAction(choice.action, to: choice.target))
        settle(host)
        XCTAssertEqual(agents()?.selectedSegment, copilot)
        XCTAssertTrue(MessagesAgent.all[copilot].installStep.contains("gh auth login"))
        try attachPicture(of: host, name: "mac-messages-copilot")
    }

    private func offScreen(_ host: NSView, size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return window
    }

    /// The grouped form lays its rows out over a few turns of the run loop.
    private func settle(_ host: NSView) {
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
        }
    }

    private func attachPicture(of host: NSView, name: String) throws {
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let picture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                    uniformTypeIdentifier: "public.png")
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

/// The section asks about the person's computer as it appears; here nobody answers.
private final class UnreachableAgentHub: AgentHubServicing {
    private let offline = URLError(.notConnectedToInternet)
    func getAgentModes() async throws -> AgentModesResponse { throw offline }
    func updateAgentMode(agent: String, mode: AgentExecutionMode) async throws -> AgentModesResponse { throw offline }
    func getMessagesComputer() async throws -> ChatComputerStatus.Computer { throw offline }
    func getAIAPIKeys() async throws -> AIAPIKeysResponse { throw offline }
    func saveAIAPIKey(serviceId: String, apiKey: String) async throws { throw offline }
    func testAIAPIKey(serviceId: String) async throws -> TestAPIKeyResponse { throw offline }
    func deleteAIAPIKey(serviceId: String) async throws { throw offline }
    func getCopilotIntegrationStatus() async throws -> CopilotIntegrationStatus { throw offline }
    func getCopilotAuthorization() async throws -> CopilotAuthorizationResponse { throw offline }
    func disconnectCopilot() async throws { throw offline }
}
#endif
