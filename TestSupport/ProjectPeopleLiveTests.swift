//  ProjectPeopleLiveTests.swift
//  ADEV-1640 (core ADEV-1637): a change somebody else makes to a project's people is drawn on an open
//  Membership tab when the core announces it, and a guest on one list sees the project's name.
//
//  The core fetches and caches the people before it says anything, so these move the cache the way it
//  does and then hand the service the same change the live stream would.

import AstridCore
import Network
import XCTest
// Compiled into both test targets (AITD-539): one copy, run on both platforms.
#if os(macOS)
@testable import Astrid_Mac
#else
@testable import Astrid_App
#endif

@MainActor
final class ProjectPeopleLiveTests: XCTestCase {

    private func user(_ id: String) -> User { User(id: id, email: "\(id)@example.com", name: id.capitalized, image: nil) }

    private var web: TaskList {
        var list = TaskList(id: "adev1640-web", name: "Web", ownerId: "lou")
        list.owner = user("lou")
        list.projectId = "p1"
        list.listMembers = [ListMember(id: "seat-gus", listId: list.id, userId: "gus", role: "member", user: user("gus"))]
        return list
    }

    private func alpha(members: [String]) -> Project {
        Project(id: "p1", name: "Alpha", ownerId: "boss", owner: user("boss"), members: members.map {
            ProjectMember(id: "pm-\($0)", projectId: "p1", userId: $0, role: "member", user: user($0))
        })
    }

    private func session(server: String = CoreSearchFixture.server) throws -> CoreSession {
        try CoreSession(cachePath: ":memory:", baseURL: server,
                        credentials: CoreSearchFixture.NoCredentials(), background: false)
    }

    private func seed(_ session: CoreSession, as signedIn: String, projects: [Project]) throws {
        var command = CoreCommand(kind: "seedCache")
        command.set("currentUser", user(signedIn))
        command.set("lists", [web])
        command.set("projects", projects)
        struct Seeded: Decodable { let seeded: Bool }
        _ = try session.runBlocking(command, as: Seeded.self)
    }

    /// Whether `userId` comes to be, or stops being, among the project's people within five seconds.
    private func waits(_ service: ProjectPeopleService, for userId: String, present: Bool) async throws -> Bool {
        for _ in 0..<100 {
            let people = service.rosters[web.id]?.fromProject.map(\.userId) ?? []
            if people.contains(userId) == present { return true }
            try await _Concurrency.Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    /// Somebody in the project hears `synced` with its lists; a guest on one list hears `list`. Both
    /// draw the people again from the cache, with nothing fetched here: this core has no server.
    func testADEV1640_aChangeOnAnotherDeviceIsDrawnOnAnOpenTab() async throws {
        let session = try session()
        try seed(session, as: "me", projects: [alpha(members: ["me", "pam"])])
        ListService.shared.adopt(web)
        let service = ProjectPeopleService(core: { session }, reloadLists: {})
        await service.read(listId: web.id, projectId: "p1", refresh: false)
        XCTAssertEqual(Set(service.rosters[web.id]?.fromProject.map(\.userId) ?? []), ["boss", "me", "pam"])

        try seed(session, as: "me", projects: [alpha(members: ["me", "pam", "zoe"])])
        service.coreDidChange(.synced(taskIds: [], listIds: [web.id]))
        let joined = try await waits(service, for: "zoe", present: true)
        XCTAssertTrue(joined, "Zoe joined on another device")

        try seed(session, as: "me", projects: [alpha(members: ["me", "zoe"])])
        service.coreDidChange(.list(id: web.id))
        let left = try await waits(service, for: "pam", present: false)
        XCTAssertTrue(left, "Pam was taken out on another device")
        await ListService.shared.reload()
    }

    /// Every announcement the core makes about a project's people reaches this service: `route` gives
    /// it whatever concerns members or projects. Taken out of a project, the reader hears no list ids.
    func testADEV1640_theCoresAnnouncementsReachTheProjectsPeople() {
        for change: CoreChange in [.synced(taskIds: [], listIds: ["web"]), .synced(taskIds: [], listIds: []),
                                   .list(id: "web")] {
            XCTAssertFalse(AppCore.audiences(for: change).isDisjoint(with: [.members, .projects]), "\(change)")
        }
    }

    /// Gus has a seat on the list and no role in its project, so only the list's member read can name it.
    func testADEV1640_aGuestSeesTheProjectsName() async throws {
        let server = try await MemberReadServer.start(answer: """
        {"members":[{"id":"gus","name":"Gus","role":"member"}],
         "projectMembers":[{"user":{"id":"boss","name":"Boss"},"projectRole":"owner","role":"admin"}],
         "project":{"id":"p1","name":"Alpha","kind":"ordinary"}}
        """)
        defer { server.stop() }
        let session = try session(server: server.address)
        try seed(session, as: "gus", projects: [])
        let service = ProjectPeopleService(core: { session }, reloadLists: {})
        await service.read(listId: web.id, projectId: "p1", refresh: true)
        let roster = try XCTUnwrap(service.rosters[web.id])
        XCTAssertEqual(roster.fromProject.map(\.userId), ["boss"])
        XCTAssertEqual(ProjectPeople.groupTitle(projectName: roster.projectName), "From Alpha")
        XCTAssertFalse(roster.canAddToProject)
    }
}

/// A server on this machine that gives every request the same JSON. The core's requests are Rust's,
/// which a `URLProtocol` stub never sees.
private final class MemberReadServer: @unchecked Sendable {
    private let listener: NWListener
    private let answer: Data
    private let queue = DispatchQueue(label: "MemberReadServer")

    var address: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    static func start(answer: String) async throws -> MemberReadServer {
        let server = try MemberReadServer(answer: Data(answer.utf8))
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            server.listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    server.listener.stateUpdateHandler = nil
                    ready.resume()
                case .failed(let error):
                    server.listener.stateUpdateHandler = nil
                    ready.resume(throwing: error)
                default: break
                }
            }
            server.listener.start(queue: server.queue)
        }
        return server
    }

    private init(answer: Data) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        self.answer = answer
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.reply(on: connection)
        }
    }

    func stop() { listener.cancel() }

    private func reply(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [answer] _, _, _, _ in
            let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(answer.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + answer, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
