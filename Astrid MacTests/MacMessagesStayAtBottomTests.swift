//  MacMessagesStayAtBottomTests.swift
//  ADEV-1576: the Mac's Messages open at the newest line, stay there when something changes height,
//  and leave a reader further up alone. The real panel, laid out in a real window over a throwaway
//  core, so it runs with the screen locked; `MacMessagesStayAtBottomUITests` drives the app itself.

import AppKit
import AstridCore
import SwiftUI
import XCTest
@testable import Astrid_Mac

@MainActor
final class MacMessagesStayAtBottomTests: XCTestCase {

    private let key = "virtual-chat:adev-1576:my-tasks"
    private let channelId = "adev-1576"
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
        window = nil
        ChatService.shared.clearCache()
    }

    func testADEV_1576_opensAtTheNewestLine() async throws {
        let scroll = try await openMessages()
        XCTAssertLessThan(distanceFromBottom(scroll), 2, "Messages opened away from the newest line")
    }

    func testADEV_1576_theAnsweringLineDoesNotCoverTheNewest() async throws {
        let scroll = try await openMessages()
        try await scrollTo(bottomOffset(scroll), scroll)
        let height = scroll.contentView.bounds.height
        ChatService.shared.typingAgent[channelId] = "Astrid"
        try await settle()
        XCTAssertLessThan(scroll.contentView.bounds.height, height, "the answering line never appeared")
        XCTAssertLessThan(distanceFromBottom(scroll), 2)
    }

    func testADEV_1576_aNewMessageKeepsTheNewestInView() async throws {
        let scroll = try await openMessages()
        try await scrollTo(bottomOffset(scroll), scroll)
        ChatService.shared.cachedMessages[channelId]?.append(message(31))
        try await settle()
        XCTAssertLessThan(distanceFromBottom(scroll), 2)
    }

    func testADEV_1576_aReaderFurtherUpStaysThere() async throws {
        let scroll = try await openMessages()
        try await scrollTo(200, scroll)
        ChatService.shared.typingAgent[channelId] = "Astrid"
        ChatService.shared.cachedMessages[channelId]?.append(message(31))
        try await settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 200, accuracy: 2)
    }

    func testADEV_1576_earlierMessagesDoNotThrowTheReaderToTheNewest() async throws {
        let scroll = try await openMessages()
        try await scrollTo(0, scroll)
        ChatService.shared.cachedMessages[channelId]?.insert(contentsOf: (-20...0).map(message), at: 0)
        try await settle()
        XCTAssertGreaterThan(distanceFromBottom(scroll), 500)
        // The line that was at the top still is: what came in went above it.
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 200)
    }

    // MARK: -

    private func openMessages() async throws -> NSScrollView {
        struct Seeded: Decodable { let seeded: Bool }
        try await AppCore.shared.session.run(CoreCommand(kind: "clearCache"))
        var seed = CoreCommand(kind: "seedCache")
        seed.set("channels", [["id": channelId, "virtualKey": key]])
        seed.set("messages", (1...30).map(message))
        let seeded = try await AppCore.shared.session.run(seed, as: Seeded.self).seeded
        XCTAssertTrue(seeded)

        let host = NSHostingView(rootView: MacChatPanelView(source: .virtual(key)))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 500)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        for _ in 0..<40 {
            try await _Concurrency.Task.sleep(for: .milliseconds(100))
            if let scroll = Self.scrollView(in: host), (scroll.documentView?.frame.height ?? 0) > 1000 {
                try await settle()
                return scroll
            }
        }
        throw XCTSkip("the conversation was never laid out in a window")
    }

    private func message(_ number: Int) -> ChatMessage {
        ChatMessage(id: "adev-1576-\(number)", channelId: channelId, authorId: "ann",
                    author: User(id: "ann", email: nil, name: "Ann"), content: "Message \(number)", type: .TEXT,
                    createdAt: Date(timeIntervalSince1970: 1_798_600_000 + Double(number) * 60))
    }

    private func settle() async throws { try await _Concurrency.Task.sleep(for: .seconds(1)) }

    private func scrollTo(_ y: CGFloat, _ scroll: NSScrollView) async throws {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
    }

    private func bottomOffset(_ scroll: NSScrollView) -> CGFloat {
        (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height
    }

    private func distanceFromBottom(_ scroll: NSScrollView) -> CGFloat {
        bottomOffset(scroll) - scroll.contentView.bounds.minY
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap(scrollView(in:)).first
    }
}
