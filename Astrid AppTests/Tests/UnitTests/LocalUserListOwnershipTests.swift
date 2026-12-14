//  LocalUserListOwnershipTests.swift
//  ADEV-881: on the unfolded Duo (no account), a list made on the device showed no add-a-task bar.
//  The core recorded nobody, so the list it created had no owner and `listAccess` refused its own
//  creator. These pin, against the pinned core, that the no-account person is recorded and owns
//  the lists they make.

import AstridCore
import XCTest
@testable import Astrid_App

final class LocalUserListOwnershipTests: XCTestCase {

    private let me = User(id: "local_ADEV881", email: nil, name: "Local User", image: nil)

    func testTheLocalUserIsRecordedThroughSeedCache_ADEV881() throws {
        let data = try JSONEncoder().encode(ConnectionModeManager.recordLocalUserCommand(me))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["kind"] as? String, "seedCache")
        XCTAssertEqual((json["currentUser"] as? [String: Any])?["id"] as? String, me.id)
        XCTAssertNil(json["lists"], "recording the person writes nothing else into the cache")
    }

    @MainActor func testAListTheLocalUserMakesTakesTheirTasks_ADEV881() async throws {
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        // A cache that already holds a task — the restore-on-launch case, where the seed's
        // empty-cache guard used to skip recording the person.
        var filled = CoreCommand(kind: "seedCache")
        filled.set("tasks", [Task(id: "t1", title: "Already here")])
        try await session.run(filled)

        try await session.run(ConnectionModeManager.recordLocalUserCommand(me))
        let list = try await session.run(ListService.createListCommand(name: "Groceries"), as: TaskList.self)

        XCTAssertTrue(ListPermissions.canAddTasks(list, userId: me.id),
                      "the person who made the list may add tasks to it, so quick-add shows")
        XCTAssertTrue(ListPermissions.canEditSettings(list, userId: me.id))
    }

    /// ADEV-903: a list made with no account before the core stamped its maker is cached with no
    /// owner under its `temp_` id. Restoring no-account mode records the person, and the core then
    /// makes the list theirs, which is what the Swift fill-in used to pretend.
    @MainActor func testAnOlderOwnerlessListBecomesTheLocalUsers_ADEV903() async throws {
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var old = TaskList(id: "temp_ADEV903", name: "Made before", privacy: .PRIVATE)
        old.ownerId = nil
        var filled = CoreCommand(kind: "seedCache")
        filled.set("tasks", [Task(id: "t1", title: "Already here")])
        filled.set("lists", [old])
        try await session.run(filled)

        try await session.run(ConnectionModeManager.recordLocalUserCommand(me))
        let lists = try await session.run(CoreCommand(kind: "lists"), as: [TaskList].self)

        let adopted = try XCTUnwrap(lists.first { $0.id == old.id })
        XCTAssertEqual(adopted.ownerId, me.id)
        XCTAssertTrue(ListPermissions.canAddTasks(adopted, userId: me.id),
                      "quick-add shows on a list made before the core named its maker")
    }
}
