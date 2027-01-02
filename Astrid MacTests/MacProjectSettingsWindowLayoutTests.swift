//  MacProjectSettingsWindowLayoutTests.swift
//  ADEV-1679: Project settings on the Mac, hosted with real people in the run's cache. Each tab fits
//  the window, as List Settings' must (AITD-483), and a picture of it is kept with the results.

#if os(macOS)
import AppKit
import AstridCore
import SwiftUI
import XCTest
@testable import Astrid_Mac

@MainActor
final class MacProjectSettingsWindowLayoutTests: XCTestCase {

    private func user(_ name: String) -> User {
        User(id: "adev1679-\(name)", email: "\(name.lowercased())@example.com", name: name, image: nil)
    }

    private func project() -> Project {
        Project(id: "adev1679-launch", name: "Launch", ownerId: user("Mia").id, owner: user("Mia"),
                members: [("Cathy", "admin"), ("Sam", "member")].map {
                    ProjectMember(id: "pm-\($0.0)", projectId: "adev1679-launch", userId: user($0.0).id,
                                  role: $0.1, user: user($0.0))
                })
    }

    /// Everybody in the project, in the cache the app reads. It only fills an empty one.
    private func seed(_ project: Project) async throws {
        struct Seeded: Decodable { let seeded: Bool }
        try await AppCore.shared.session.run(CoreCommand(kind: "clearCache"))
        var command = CoreCommand(kind: "seedCache")
        command.set("currentUser", user("Mia"))
        command.set("projects", [project])
        let seeded = try await AppCore.shared.session.run(command, as: Seeded.self).seeded
        XCTAssertTrue(seeded)
        await ProjectPeopleService.shared.read(listId: nil, projectId: project.id, refresh: false)
        XCTAssertEqual(ProjectPeopleService.shared.roster(for: project)?.fromProject.count, 3)
    }

    func testADEV1679_eachTabFitsTheWindow() async throws {
        let project = project()
        try await seed(project)
        let size = MacSettingsLayout.windowSize
        for tab in [ListSettingsLayout.TabId.membership, ListSettingsLayout.TabId.admin, ListSettingsLayout.TabId.projectAgents] {
            let window = MacProjectSettingsWindow(project: project, initialTab: tab, showsPeople: true, canEdit: true)
            let asked = NSHostingController(rootView: window.content).sizeThatFits(in: size).height
            XCTAssertLessThanOrEqual(asked, size.height, "\(tab) clips the title and Done")
            try await attachPicture(of: window, size: size, name: "ADEV-1679-mac-\(tab)")
        }
        try await AppCore.shared.session.run(CoreCommand(kind: "clearCache"))
    }

    private func attachPicture(of view: some View, size: CGSize, name: String) async throws {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        for _ in 0..<10 {
            try await _Concurrency.Task.sleep(nanoseconds: 50_000_000)
            host.layoutSubtreeIfNeeded()
        }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let picture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                    uniformTypeIdentifier: "public.png")
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
#endif
