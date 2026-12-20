//  ListStatusFilterTests.swift
//  ADEV-969 — "Add task state, multi-select as filter for lists. Ability to show only ideas,
//  ready, doing, or just waiting and ideas." The rule is web's `lib/status-filter.ts` (ADEV-397):
//  the stored value names the HIDDEN board columns, nothing hidden shows all.
//
//  ADEV-993 — the value is the list's `filterHiddenStatuses`, saved on the server like every
//  filter, and the core applies it (`rowsForList`, the board's cards). The rule's own cases live
//  in astrid-core (`contracts/fixtures/status-filter.json`); these pin the Apple half: what is
//  sent, what is read, the device values moved up once, and the core's answer reaching the rows.

import XCTest
import Combine
import AstridCore
@testable import Astrid_App

@MainActor
final class ListStatusFilterTests: XCTestCase {

    private func task(_ id: String, role: String? = nil, completed: Bool = false,
                      listIds: [String] = ["l1"]) -> Task {
        var t = Task(id: id, title: id, completed: completed)
        t.statusRole = role
        t.listIds = listIds
        return t
    }

    private var all: [Task] {
        [task("ideas"), task("ready", role: "ready"), task("doing", role: "doing"),
         task("waiting", role: "waiting"), task("done", role: "doing", completed: true)]
    }
    private let columns = ListStatusFilter.columns()

    /// Hide every column but `shown` — what unticking the rest in the picker leaves.
    private func showOnly(_ shown: [String]) -> [String] {
        columns.map(\.id).filter { !shown.contains($0) }
    }

    private func list(hiding hidden: [String], completion: String = "all") -> TaskList {
        var list = TaskList(id: "l1", name: "l1")
        list.filterCompletion = completion
        list.filterHiddenStatuses = ListStatusFilter.format(hidden)
        return list
    }

    private func rows(_ list: TaskList, session: CoreSession) async -> Set<String> {
        let model = ListRowsModel(session: session, tasksChanged: Empty().eraseToAnyPublisher())
        await model.load(.init(listId: list.id, list: list, subtaskDisplay: "under_parent", currentUserId: "me"))
        return Set(model.ids(for: list.id) ?? [])
    }

    // MARK: - The core filters (ADEV-993)

    /// The list shows only the states picked — answered by the core from the list's own value,
    /// with nothing filtered after it — and Task Completion still decides which completed tasks
    /// Done can show.
    func testADEV993_theCoreShowsOnlyThePickedStates() async throws {
        let session = try CoreSearchFixture.session(seeding: all)
        let waitingAndIdeas = await rows(list(hiding: showOnly(["waiting", ListStatusFilter.inboxColumnId])),
                                         session: session)
        XCTAssertEqual(waitingAndIdeas, ["ideas", "waiting"], "Waiting and Ideas")
        let onlyDone = await rows(list(hiding: showOnly([ListStatusFilter.doneColumnId])), session: session)
        XCTAssertEqual(onlyDone, ["done"], "a completed task is Done whatever its role")
        let everything = await rows(list(hiding: []), session: session)
        XCTAssertEqual(everything, ["ideas", "ready", "doing", "waiting", "done"])
        let narrowed = await rows(list(hiding: showOnly([ListStatusFilter.doneColumnId]), completion: "incomplete"),
                                  session: session)
        XCTAssertEqual(narrowed, [], "only Done, but the list hides completed tasks: nothing")
    }

    /// What the settings save is what the core keeps and filters the cached list by: the
    /// payload's key, through the list service's fields, into the core's `updateList`.
    func testADEV993_aSavedFilterIsKeptByTheCoreAndFiltersTheCachedList() async throws {
        // One seed: the core seeds only an empty cache, so the list goes in with the tasks.
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var seed = CoreCommand(kind: "seedCache")
        seed.set("tasks", all)
        seed.set("lists", [TaskList(id: "l1", name: "l1")])
        struct Seeded: Decodable { let seeded: Bool }
        XCTAssertTrue(try session.runBlocking(seed, as: Seeded.self).seeded)

        let original = TaskList(id: "l1", name: "l1")
        var picked = original
        picked.filterCompletion = "all"
        picked.filterHiddenStatuses = "waiting,__done__"
        let updates = ListSettingsPayload.updates(original: original, updated: picked)
        let saved = try await session.run(
            CoreCommand(kind: "updateList", ["listId": .value("l1"), "changes": .value(ListService.fields(from: updates))]),
            as: TaskList.self)
        XCTAssertEqual(saved.filterHiddenStatuses, "waiting,__done__", "the core keeps it on the list")

        let model = ListRowsModel(session: session, tasksChanged: Empty().eraseToAnyPublisher())
        await model.load(.init(listId: "l1", subtaskDisplay: "under_parent", currentUserId: "me"))
        XCTAssertEqual(Set(model.ids(for: "l1") ?? []), ["ideas", "ready", "doing"], "from the cache alone")

        let cleared = try await session.run(
            CoreCommand(kind: "updateList", ["listId": .value("l1"), "changes": .value(ListService.fields(
                from: ListSettingsPayload.updates(original: saved, updated: { var l = saved; l.filterHiddenStatuses = nil; return l }())))]),
            as: TaskList.self)
        XCTAssertNil(cleared.filterHiddenStatuses, "show all clears it")
    }

    // MARK: - Saved and read (ADEV-993)

    /// Only a change is sent, and "show all" is sent as null — an omitted key would leave the old
    /// filter on the server.
    func testADEV993_listSettingsSendTheBoardStateFilter() {
        let plain = TaskList(id: "l1", name: "l1")
        var picked = plain
        picked.filterHiddenStatuses = "waiting,__done__"
        XCTAssertEqual(ListSettingsPayload.updates(original: plain, updated: picked)["filterHiddenStatuses"] as? String,
                       "waiting,__done__")
        XCTAssertTrue(ListSettingsPayload.updates(original: picked, updated: plain)["filterHiddenStatuses"] is NSNull)
        XCTAssertNil(ListSettingsPayload.updates(original: picked, updated: picked)["filterHiddenStatuses"])
        var renamed = picked
        renamed.name = "Renamed"
        XCTAssertNil(ListSettingsPayload.updates(original: picked, updated: renamed)["filterHiddenStatuses"],
                     "a rename does not carry the filter")
    }

    func testADEV993_aListReadsItsBoardStateFilterFromTheServer() throws {
        let json = #"{"id":"l1","name":"Work","filterHiddenStatuses":"waiting, __done__,,"}"#
        let list = try JSONDecoder().decode(TaskList.self, from: Data(json.utf8))
        XCTAssertEqual(list.filterHiddenStatuses, "waiting, __done__,,")
        XCTAssertEqual(ListStatusFilter.hidden(in: list), ["waiting", "__done__"])
        XCTAssertEqual(ListStatusFilter.hidden(in: TaskList(id: "l2", name: "Home")), [])
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(list)) as? [String: Any]
        XCTAssertEqual(encoded?["filterHiddenStatuses"] as? String, "waiting, __done__,,",
                       "the list handed to the core carries it")
    }

    // MARK: - The device's values, moved up once (ADEV-993)

    func testADEV993_eachDeviceValueMovesUpToItsListOnce() {
        let defaults = UserDefaults(suiteName: "ADEV993-\(UUID().uuidString)")!
        defaults.set("waiting", forKey: "list.hiddenStatuses.u1.l1")
        defaults.set("doing", forKey: "list.hiddenStatuses.u1.l2")
        defaults.set("__done__", forKey: "list.hiddenStatuses.u1.later")
        defaults.set("ready", forKey: "list.hiddenStatuses.u2.l1")
        defaults.set(" , ", forKey: "list.hiddenStatuses.u1.junk")
        var l2 = TaskList(id: "l2", name: "l2")
        l2.filterHiddenStatuses = "ready"   // set on web already: the server's value wins
        let lists = [TaskList(id: "l1", name: "l1"), l2, TaskList(id: "junk", name: "junk")]
        let values = ListStatusFilterDeviceValues(defaults: defaults, userId: "u1")

        XCTAssertEqual(values.takeMoves(lists: lists), ["l1": "waiting"])
        XCTAssertEqual(values.takeMoves(lists: lists), [:], "once")
        XCTAssertNil(defaults.string(forKey: "list.hiddenStatuses.u1.l1"))
        XCTAssertNil(defaults.string(forKey: "list.hiddenStatuses.u1.l2"), "forgotten either way")
        XCTAssertEqual(defaults.string(forKey: "list.hiddenStatuses.u1.later"), "__done__",
                       "a list not synced yet keeps its value until it arrives")
        XCTAssertEqual(defaults.string(forKey: "list.hiddenStatuses.u2.l1"), "ready", "another person's is theirs")
        XCTAssertEqual(values.takeMoves(lists: [TaskList(id: "later", name: "later")]), ["later": "__done__"])
        XCTAssertEqual(ListStatusFilterDeviceValues(defaults: defaults, userId: nil).takeMoves(lists: lists), [:])
    }

    // MARK: - The choices

    /// Unticking the last state shown is an empty selection, and an empty selection is all.
    func testADEV969_anEmptySelectionIsAllStates() {
        var hidden: [String] = []
        for column in columns { hidden = ListStatusFilter.toggle(column.id, hidden: hidden, columns: columns) }
        XCTAssertEqual(hidden, [], "unticking everything shows everything, never an empty list")
        XCTAssertEqual(ListStatusFilter.toggle("waiting", hidden: [], columns: columns), ["waiting"])
        XCTAssertEqual(ListStatusFilter.toggle("waiting", hidden: ["waiting", "doing"], columns: columns), ["doing"])
    }

    /// The stored value is web's: comma-separated hidden ids, nil for none; junk hides nothing.
    func testADEV969_theStoredValueIsWebs() {
        XCTAssertEqual(ListStatusFilter.format(["waiting", "__done__", "waiting"]), "waiting,__done__")
        XCTAssertNil(ListStatusFilter.format([]))
        XCTAssertEqual(ListStatusFilter.parse("waiting, __done__,,"), ["waiting", "__done__"])
        XCTAssertEqual(ListStatusFilter.parse(nil), [])
        XCTAssertEqual(ListStatusFilter.inboxColumnId, "__inbox__")
        XCTAssertEqual(ListStatusFilter.doneColumnId, "__done__")
    }

    func testADEV969_theChoicesAreTheBoardsColumnsInTheBoardsWords() {
        XCTAssertEqual(columns.map(\.id), ["__inbox__", "ready", "doing", "waiting", "__done__"])
        XCTAssertEqual(columns.map(\.name), ["board.status.inbox", "board.status.ready", "board.status.doing",
                                             "board.status.waiting", "board.status.done"]
            .map { NSLocalizedString($0, comment: "") })
        let board = ListStatusFilter.columns(customStates: [
            ProjectCustomState(role: "waiting", name: "Blocked"),
            ProjectCustomState(role: "custom-review", name: "Review", order: 5),
        ])
        XCTAssertEqual(board.map(\.id), ["__inbox__", "ready", "doing", "waiting", "custom-review", "__done__"])
        XCTAssertEqual(board.first { $0.id == "waiting" }?.name, "Blocked", "a board's rename wins")
    }

    func testADEV969_theSummarySaysWhatIsShown() {
        XCTAssertEqual(ListStatusFilter.summary(hidden: [], columns: columns),
                       NSLocalizedString("lists.board_state.all", comment: ""))
        XCTAssertEqual(ListStatusFilter.summary(hidden: showOnly(["waiting"]), columns: columns),
                       NSLocalizedString("board.status.waiting", comment: ""))
        XCTAssertEqual(ListStatusFilter.summary(hidden: showOnly(["waiting", "__inbox__"]), columns: columns),
                       String(format: NSLocalizedString("lists.board_state.shown", comment: ""), 2, 5))
    }

    // MARK: - The filter button

    /// The list's own value lights the button, on the list and — since the core hides those
    /// cards there too — on the board.
    func testADEV993_aStateFilterLightsTheFilterButtonInBothViews() {
        let plain = TaskList(id: "l1", name: "l1")
        XCTAssertFalse(ListViewFilters.hidesTasksInList(plain))
        let picked = list(hiding: ["waiting"], completion: "default")
        XCTAssertTrue(ListViewFilters.hidesTasks(picked, onBoard: false))
        XCTAssertTrue(ListViewFilters.hidesTasks(picked, onBoard: true))
    }
}
