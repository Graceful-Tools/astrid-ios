//  OpenedBoardColumnsTests.swift
//  ADEV-1643 (core ADEV-1630): somebody on one list, who is not in its project, gets the board's own
//  columns. Drawing the board or the list is what makes the core read them; it then says `synced`
//  naming the list, and the board asks again. The app reads nothing itself.

import AstridCore
import Combine
import XCTest
// Compiled into both test targets (AITD-539): one copy, run on both platforms.
#if os(macOS)
@testable import Astrid_Mac
#else
@testable import Astrid_App
#endif

@MainActor
final class OpenedBoardColumnsTests: XCTestCase {

    private let listId = "adev1643-list"

    /// A signed-in core with its background loops running, holding the list as the collection sends
    /// it (no columns) and no project, against a server that names a column on the list's own read.
    private func openedCore(privacy: TaskList.Privacy) async throws -> (core: CoreSession, server: LoopbackServer) {
        let path = "/api/v1/lists/\(listId)"
        let answer = """
        {"list":{"id":"\(listId)","name":"Bugs","privacy":"\(privacy.rawValue)","ownerId":"lou","projectId":"p9",
         "boardStates":[{"role":"custom-triage","name":"Triage","order":0}]}}
        """
        let server = try await LoopbackServer.start { $0.hasPrefix("GET \(path) ") ? answer : nil }
        let core = try CoreSession(cachePath: ":memory:", baseURL: server.address,
                                   credentials: SignedIn(), background: true)
        var list = TaskList(id: listId, name: "Bugs", privacy: privacy, ownerId: "lou", projectId: "p9")
        list.boardStates = nil
        var seed = CoreCommand(kind: "seedCache")
        seed.set("currentUser", User(id: "gus", email: "gus@example.com", name: "Gus", image: nil))
        seed.set("lists", [list])
        seed.set("projects", [Project]())
        try await core.run(seed)
        return (core, server)
    }

    /// The board, redrawn by the change the core announces and by nothing else. A public list goes
    /// the same way, which is what let the app's own read of one go (ADEV-1349).
    func testADEV1643_openingABoardBringsItsOwnColumns() async throws {
        for privacy: TaskList.Privacy in [.PRIVATE, .PUBLIC] {
            let (core, server) = try await openedCore(privacy: privacy)
            defer { core.stop(); server.stop() }
            let changed = PassthroughSubject<Void, Never>()
            let id = listId
            core.subscribe(Listener { change in
                guard case .synced(_, let listIds) = change, listIds.contains(id) else { return }
                changed.send(())
            })
            let board = BoardModel(session: core, changed: changed.eraseToAnyPublisher())
            await board.load(.init(listId: listId))
            await waitUntil(board, timeout: 10, "\(privacy): the custom column") {
                board.columns.contains { $0.id == "custom-triage" && $0.name == "Triage" }
            }
        }
    }

    /// In list view no board is asked for: the rows' command counts as opening it too.
    func testADEV1643_openingAListInListViewBringsThemToo() async throws {
        let (core, server) = try await openedCore(privacy: .PRIVATE)
        defer { core.stop(); server.stop() }
        let heard = expectation(description: "synced, naming the list")
        heard.assertForOverFulfill = false
        let id = listId
        core.subscribe(Listener { change in
            if case .synced(_, let listIds) = change, listIds.contains(id) { heard.fulfill() }
        })
        _ = await ListRowsModel.rowIds(for: .init(listId: listId), session: core)
        await fulfillment(of: [heard], timeout: 10)
        let lists = try await core.run(CoreCommand(kind: "lists"), as: [TaskList].self)
        XCTAssertEqual(lists.first { $0.id == listId }?.boardStates?.map(\.name), ["Triage"])
    }

    /// The change reaches the service the board redraws from.
    func testADEV1643_theChangeReachesTheLists() {
        XCTAssertTrue(AppCore.audiences(for: .synced(taskIds: [], listIds: [listId])).contains(.lists))
    }
}

private final class SignedIn: CoreCredentialStore, @unchecked Sendable {
    func get(key: String) -> String? { key == "astrid.session-cookie" ? "next-auth.session-token=test" : nil }
    func set(key: String, value: String) -> Bool { true }
    func delete(key: String) -> Bool { true }
}

private final class Listener: CoreChangeListener, @unchecked Sendable {
    private let onChange: @Sendable (CoreChange) -> Void
    init(_ onChange: @escaping @Sendable (CoreChange) -> Void) { self.onChange = onChange }
    func onChange(changeJson: String) { onChange(CoreChange(json: changeJson)) }
}
