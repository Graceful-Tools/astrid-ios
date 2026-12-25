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
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        // The grouped form lays its rows out over a few turns of the run loop.
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
        }

        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let picture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                    uniformTypeIdentifier: "public.png")
        picture.name = "mac-agent-rows"
        picture.lifetime = .keepAlways
        add(picture)

        let choices = descendants(of: host).compactMap { $0 as? NSSegmentedControl }
        XCTAssertEqual(choices.map(\.segmentCount), [3, 3, 3], "one three-way choice per agent")
        for choice in choices {
            let frame = choice.convert(choice.bounds, to: host)
            XCTAssertTrue(host.bounds.minX <= frame.minX && frame.maxX <= host.bounds.maxX, "\(frame) runs out of the window")
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
#endif
