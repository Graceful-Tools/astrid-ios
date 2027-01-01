//  MacNotificationBellTests.swift
//  ADEV-1407: the bell in the Mac sidebar's header and its list, drawn off screen to be looked at,
//  and what opening a task from it does to the content area. `NotificationBellTests` (iOS) holds
//  the shared model and wording.

#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Astrid_Mac

@MainActor
final class MacNotificationBellTests: XCTestCase {

    /// Chat draws no task detail, so a task opened over it would not appear.
    func testADEV_1407OpeningATaskLeavesChat() {
        XCTAssertEqual(MacDetailPresentation.mode(toShowTaskFrom: .chat), .list)
        XCTAssertEqual(MacDetailPresentation.mode(toShowTaskFrom: .list), .list)
        XCTAssertEqual(MacDetailPresentation.mode(toShowTaskFrom: .board), .board)
    }

    func testADEV_1407Pictures() async throws {
        let previous = AuthManager.shared.currentUser
        AuthManager.shared.currentUser = User(id: "u1", email: "a@example.com")
        defer { AuthManager.shared.currentUser = previous }

        let inbox = NotificationInbox(unreadCount: 12, notifications: [
            InboxNotification(id: "n1", kind: "commented", actorName: "Claude", taskId: "t1", taskTitle: "Book flights",
                              taskIdentifier: "AST-142", isRead: false, createdAt: "2026-09-07T11:00:00Z"),
            InboxNotification(id: "n2", kind: "agent_quiet", taskId: "t2",
                              taskTitle: "A title long enough that it has to end in an ellipsis on one line",
                              taskIdentifier: "AST-9", isRead: true, createdAt: "2026-09-07T11:00:00Z"),
        ])
        let model = NotificationsModel(source: .init(cached: { inbox }, refresh: { inbox }, markAllRead: { inbox },
                                                     markTaskRead: { _ in inbox }))
        await model.load()

        try attach(SidebarBrandHeader(primary: Theme.textPrimary, muted: Theme.textMuted, isSearchActive: false,
                                      notifications: model, onSearch: {}).padding(),
                   size: NSSize(width: MacLayout.sidebarIdealWidth, height: 80), name: "mac-header")
        try attach(NotificationListContent(model: model, onOpen: { _ in }),
                   size: NSSize(width: NotificationListContent.width, height: 240), name: "mac-list")
    }

    private func attach(_ view: some View, size: NSSize, name: String) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        for _ in 0..<6 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
        }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let picture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                    uniformTypeIdentifier: "public.png")
        picture.name = "ADEV-1407-\(name)"
        picture.lifetime = .keepAlways
        add(picture)
    }
}
#endif
