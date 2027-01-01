import AstridCore
import Network
import XCTest
@testable import Astrid_App

/// ADEV-1329: the core answers a pass the server refused with `fetched: false`, not with an error,
/// and the app only looked for a rejected session among errors. The person kept seeing old tasks
/// and was never asked to sign in again.
@MainActor
final class RejectedSessionSyncTests: XCTestCase {

    private let stampKey = "last_sync_timestamp"
    private var savedStamp: Any?

    override func setUp() async throws {
        savedStamp = UserDefaults.standard.object(forKey: stampKey)
        UserDefaults.standard.removeObject(forKey: stampKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedStamp, forKey: stampKey)
    }

    /// How many times a pass against `baseURL` asked for the session to be checked again.
    private func rechecks(after baseURL: String) async throws -> Int {
        var count = 0
        let core = try CoreSession(cachePath: ":memory:", baseURL: baseURL,
                                   credentials: CoreSearchFixture.NoCredentials(), background: false)
        let sync = SyncManager(core: core, recheckSession: { count += 1 })
        try await sync.performFullSync()
        XCTAssertNil(sync.lastSyncDate)
        return count
    }

    func testADEV1329_aPassTheServerRefusedRechecksTheSession() async throws {
        let server = try await OneAnswerServer(status: "401 Unauthorized", body: #"{"error":"Unauthorized"}"#)
        defer { server.stop() }
        let count = try await rechecks(after: server.baseURL)
        XCTAssertEqual(count, 1, "a rejected session never fetches again: the person has to sign in")
    }

    func testADEV1329_noNetworkAndAServerErrorDoNot() async throws {
        let offline = try await rechecks(after: "http://127.0.0.1:9")
        XCTAssertEqual(offline, 0, "offline is not signed out")

        let server = try await OneAnswerServer(status: "500 Internal Server Error", body: #"{"error":"boom"}"#)
        defer { server.stop() }
        let broken = try await rechecks(after: server.baseURL)
        XCTAssertEqual(broken, 0, "a broken server says nothing about the session")
    }

    // MARK: ADEV-1583 — removed from a project while offline

    /// Matrix row L1: the lists that came with the project go on the first pass after reconnecting.
    func testADEV1583_somebodyRemovedWhileOfflineLosesTheListsOnTheNextPass() async throws {
        let server = try await OneAnswerServer(
            status: "200 OK",
            body: #"{"lists":[],"tasks":[],"projects":[],"deletedIds":["web"],"serverTime":"2026-12-31T00:00:00.000Z"}"#)
        defer { server.stop() }
        let core = try CoreSession(cachePath: ":memory:", baseURL: server.baseURL,
                                   credentials: SignedInCredentials(), background: false)
        var web = TaskList(id: "web", name: "Web", ownerId: "lou")
        web.projectId = "p1"
        var seed = CoreCommand(kind: "seedCache")
        seed.set("currentUser", User(id: "me", email: "me@example.com", name: "Me", image: nil))
        seed.set("lists", [web])
        seed.set("projects", [Project(id: "p1", name: "Alpha", ownerId: "boss",
                                      members: [ProjectMember(id: "pm", userId: "me", role: "member")])])
        try await core.run(seed)
        let before = try await core.run(CoreCommand(kind: "lists"), as: [TaskList].self)
        XCTAssertEqual(before.map(\.id), ["web"], "offline, the cache still holds it")

        try await SyncManager(core: core, recheckSession: {}).performFullSync()
        let after = try await core.run(CoreCommand(kind: "lists"), as: [TaskList].self)
        XCTAssertEqual(after.map(\.id), [])
    }

    // MARK: ADEV-1654 — somebody with no tasks of their own

    /// A new collaborator: the only task on the shared list is another person's, assigned to
    /// nobody. A full sync took that for a mixed-up account and emptied the app.
    func testADEV1654_aFullSyncKeepsASharedListWhoseTasksAreAllOtherPeoples() async throws {
        let server = try await OneAnswerServer(
            status: "200 OK",
            body: #"{"lists":[{"id":"team","name":"Team","ownerId":"lou"}],"#
                + #""tasks":[{"id":"t1","title":"Lou's","creatorId":"lou","listIds":["team"],"#
                + #""priority":0,"completed":false}],"projects":[],"deletedIds":[],"#
                + #""serverTime":"2026-12-31T00:00:00.000Z"}"#)
        defer { server.stop() }
        let me = User(id: "me", email: "me@example.com", name: "Me", image: nil)
        var team = TaskList(id: "team", name: "Team", ownerId: "lou")
        team.listMembers = [ListMember(id: "m1", listId: "team", userId: "me", role: "member")]
        let task = Task(id: "t1", title: "Lou's", creatorId: "lou", listIds: ["team"])
        var seed = CoreCommand(kind: "seedCache")
        seed.set("currentUser", me)
        seed.set("lists", [team])
        seed.set("tasks", [task])

        // The screens read the app's own core; the pass runs on one that can reach the server.
        // The core seeds an empty cache only, and another test may have left rows in this one.
        struct Seeded: Decodable { let seeded: Bool }
        let screens = AppCore.shared.session
        try await screens.run(CoreCommand(kind: "clearCache"))
        let onScreen = try await screens.run(seed, as: Seeded.self)
        XCTAssertTrue(onScreen.seeded, "precondition: the screens have something to lose")
        let core = try CoreSession(cachePath: ":memory:", baseURL: server.baseURL,
                                   credentials: SignedInCredentials(), background: false)
        try await core.run(seed)
        let previous = AuthManager.shared.currentUser
        AuthManager.shared.currentUser = me

        let sync = SyncManager(core: core, recheckSession: {})
        try await sync.performFullSync()
        let tasks = TaskService.shared.tasks.map(\.id)
        let lists = ListService.shared.lists.map(\.id)
        let completed = sync.hasCompletedInitialSync

        AuthManager.shared.currentUser = previous
        try await screens.run(CoreCommand(kind: "clearCache"))
        TaskService.shared.clearCache()
        ListService.shared.clearCache()

        XCTAssertNotNil(sync.lastSyncDate, "precondition: the pass fetched something")
        XCTAssertTrue(tasks.contains("t1"), "another person's task on a shared list is theirs to see")
        XCTAssertTrue(lists.contains("team"))
        XCTAssertTrue(completed, "nor is the app sent back to loading")
    }

    // MARK: ADEV-1336 — refused where nobody asked

    /// The core's own loops, against a server that refuses the session, say so without a refresh.
    func testADEV1336_theCoreSaysWhenItIsRefusedInTheBackground() async throws {
        let server = try await OneAnswerServer(status: "401 Unauthorized", body: #"{"error":"Unauthorized"}"#)
        defer { server.stop() }
        let core = try CoreSession(cachePath: ":memory:", baseURL: server.baseURL,
                                   credentials: SignedInCredentials(), background: true)
        defer { core.stop() }
        let heard = XCTestExpectation(description: "sessionRefused")
        core.subscribe(RefusalListener { heard.fulfill() })
        await fulfillment(of: [heard], timeout: 10)
    }

    func testADEV1336_aBackgroundRefusalRechecksTheSession_andReReadsNothing() async throws {
        XCTAssertEqual(CoreChange(json: #"{"change":"sessionRefused"}"#), .sessionRefused)
        XCTAssertEqual(AppCore.audiences(for: .sessionRefused), [], "nothing in the cache moved")

        var count = 0
        let core = try CoreSession(cachePath: ":memory:", baseURL: "http://127.0.0.1:9",
                                   credentials: CoreSearchFixture.NoCredentials(), background: false)
        await SyncManager(core: core, recheckSession: { count += 1 }).sessionRefusedInBackground()
        XCTAssertEqual(count, 1)
    }
}

/// Somebody signed in, with a session the server may no longer accept.
private final class SignedInCredentials: CoreCredentialStore, @unchecked Sendable {
    func get(key: String) -> String? { key == "astrid.session-cookie" ? "next-auth.session-token=old" : nil }
    func set(key: String, value: String) -> Bool { true }
    func delete(key: String) -> Bool { true }
}

private final class RefusalListener: CoreChangeListener, @unchecked Sendable {
    private let onRefusal: @Sendable () -> Void
    init(_ onRefusal: @escaping @Sendable () -> Void) { self.onRefusal = onRefusal }
    func onChange(changeJson: String) {
        if CoreChange(json: changeJson) == .sessionRefused { onRefusal() }
    }
}

/// A server on this machine that gives every request the same answer. The core has its own network
/// stack, so `StubURLProtocol` cannot stand in for it.
private final class OneAnswerServer: @unchecked Sendable {
    private let listener: NWListener
    var baseURL: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    init(status: String, body: String) async throws {
        let answer = Data(("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)").utf8)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(content: answer, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let ready = XCTestExpectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        let waited = await XCTWaiter().fulfillment(of: [ready], timeout: 10)
        guard waited == .completed else { throw URLError(.cannotConnectToHost) }
    }

    func stop() { listener.cancel() }
}
