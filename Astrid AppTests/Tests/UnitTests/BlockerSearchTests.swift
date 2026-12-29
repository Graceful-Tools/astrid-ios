//  BlockerSearchTests.swift
//  ADEV-1449: the one "waiting on" search, behind the move-to-Waiting prompt and task details'
//  pickers. On an in-memory core, which answers from its cache as it does offline.

import XCTest
@testable import Astrid_App

@MainActor
final class BlockerSearchTests: XCTestCase {
    private let me = Task(id: "me", title: "Paint the shed", identifier: "ADEV-7")
    private let paint = Task(id: "paint", title: "Order the paint", identifier: "ADEV-42")
    private let brushes = Task(id: "brushes", title: "Clean the paint brushes")

    private func makeSearch(for task: Task? = nil, excluding: [String] = []) throws -> BlockerSearch {
        let core = try CoreSearchFixture.session(seeding: [me, paint, brushes])
        return BlockerSearch(task: task ?? me, excludedIds: excluding,
                             service: TaskBlockerService(core: { core }), debounce: .zero)
    }

    private func ask(_ search: BlockerSearch, _ query: String) async -> [String] {
        search.query = query
        await search.search()
        return search.hits.map(\.id).sorted()
    }

    func testADEV1449_itFindsATaskByNameAndById() async throws {
        let search = try makeSearch()
        let byName = await ask(search, "paint")
        XCTAssertEqual(byName, ["brushes", "paint"], "never the task itself")
        let byId = await ask(search, "adev-42")
        XCTAssertEqual(byId, ["paint"])
    }

    /// Quick add asks for a task it has not made yet.
    func testADEV1449_itFindsATaskForOneStillBeingTyped() async throws {
        let search = try makeSearch(for: Task(id: WaitCondition.draftTaskId, title: "New"))
        await search.excludeLinkedTasks()
        let hits = await ask(search, "ADEV-42")
        XCTAssertEqual(hits, ["paint"])
    }

    func testADEV1449_aResultShowsItsIdThenItsTitle() async throws {
        let search = try makeSearch()
        _ = await ask(search, "order")
        XCTAssertEqual(search.hits.map(TaskBlockers.resultLabel), ["ADEV-42 · Order the paint"])
        _ = await ask(search, "brushes")
        XCTAssertEqual(search.hits.map(TaskBlockers.resultLabel), ["Clean the paint brushes"], "no id, no separator")
    }

    func testADEV1449_whatIsAlreadyLinkedIsLeftOut() async throws {
        let hits = await ask(try makeSearch(excluding: ["paint"]), "paint")
        XCTAssertEqual(hits, ["brushes"])
        let blocker = TaskBlocker(id: "b1", title: "B1", identifier: nil, completed: false, hidden: nil)
        XCTAssertEqual(TaskBlockers.excludedIds(blockedBy: [blocker], dependentIds: ["d1"]), ["b1", "d1"],
                       "what blocks it and what waits on it: either would make a cycle")
    }

    func testADEV1449_anAddedResultGoesAndComesBackWhenTheAddFails() async throws {
        let search = try makeSearch()
        _ = await ask(search, "order")
        let hit = try XCTUnwrap(search.hits.first)
        search.setAdded(true, hit)
        XCTAssertTrue(search.hits.isEmpty)
        search.setAdded(false, hit)
        XCTAssertEqual(search.hits, [hit])
    }

    func testADEV1449_noResultsIsSaidOnlyOfASearchThatHasRun() async throws {
        let search = try makeSearch()
        search.query = "zebra"
        XCTAssertFalse(search.hasNoResults, "not while it is still looking")
        await search.search()
        XCTAssertTrue(search.hasNoResults)
        _ = await ask(search, "z")
        XCTAssertFalse(search.hasNoResults, "too short to have been a search")
        _ = await ask(search, "paint")
        XCTAssertFalse(search.hasNoResults)
    }
}
