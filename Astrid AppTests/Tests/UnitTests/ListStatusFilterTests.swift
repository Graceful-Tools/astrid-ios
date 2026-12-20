//  ListStatusFilterTests.swift
//  ADEV-969 — "Add task state, multi-select as filter for lists. Ability to show only ideas,
//  ready, doing, or just waiting and ideas." The rule is web's `lib/status-filter.ts` (ADEV-397):
//  the stored value names the HIDDEN board columns, nothing hidden shows all.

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

    private var ideas: Task { task("ideas") }
    private var ready: Task { task("ready", role: "ready") }
    private var doing: Task { task("doing", role: "doing") }
    private var waiting: Task { task("waiting", role: "waiting") }
    private var done: Task { task("done", role: "doing", completed: true) }
    private var all: [Task] { [ideas, ready, doing, waiting, done] }
    private let columns = ListStatusFilter.columns()

    /// Hide every column but `shown` — what unticking the rest in the picker leaves.
    private func showOnly(_ shown: [String]) -> [String] {
        columns.map(\.id).filter { !shown.contains($0) }
    }

    private func visible(_ hidden: [String]) -> [String] {
        all.filter { ListStatusFilter.matches($0, hidden: hidden) }.map(\.id)
    }

    // MARK: - The rule

    func testADEV969_nothingHiddenShowsEveryState() {
        XCTAssertEqual(visible([]), ["ideas", "ready", "doing", "waiting", "done"])
    }

    func testADEV969_eachStateCanBeShownAlone() {
        XCTAssertEqual(visible(showOnly([ListStatusFilter.inboxColumnId])), ["ideas"], "only ideas")
        XCTAssertEqual(visible(showOnly(["ready"])), ["ready"])
        XCTAssertEqual(visible(showOnly(["doing"])), ["doing"])
        XCTAssertEqual(visible(showOnly(["waiting"])), ["waiting"])
        XCTAssertEqual(visible(showOnly([ListStatusFilter.doneColumnId])), ["done"])
    }

    func testADEV969_severalStatesTogether_waitingAndIdeas() {
        XCTAssertEqual(visible(showOnly(["waiting", ListStatusFilter.inboxColumnId])), ["ideas", "waiting"])
    }

    /// A completed task is Done whatever role it kept, as on the board — so hiding Done hides
    /// every completed task, and showing only Doing never brings a finished one back.
    func testADEV969_aCompletedTaskIsDoneWhateverItsRole() {
        XCTAssertEqual(ListStatusFilter.columnId(of: done), ListStatusFilter.doneColumnId)
        XCTAssertEqual(visible([ListStatusFilter.doneColumnId]), ["ideas", "ready", "doing", "waiting"])
        XCTAssertEqual(visible(showOnly(["doing"])), ["doing"])
    }

    func testADEV969_aBlankRoleIsIdeasAndACustomRoleIsItsOwnColumn() {
        XCTAssertEqual(ListStatusFilter.columnId(completed: false, statusRole: ""), ListStatusFilter.inboxColumnId)
        XCTAssertEqual(ListStatusFilter.columnId(completed: false, statusRole: nil), ListStatusFilter.inboxColumnId)
        let review = task("review", role: "custom-review")
        XCTAssertFalse(ListStatusFilter.matches(review, hidden: ["custom-review"]))
        XCTAssertTrue(ListStatusFilter.matches(review, hidden: ["waiting"]))
    }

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

    // MARK: - The choices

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

    // MARK: - The store

    func testADEV969_theStoreKeepsEachPersonsFilterPerList() {
        let defaults = UserDefaults(suiteName: "ADEV969-\(UUID().uuidString)")!
        var user = "u1"
        let store = ListStatusFilterStore(defaults: defaults, userId: { user })
        store.setHidden(["waiting"], listId: "l1")
        XCTAssertEqual(store.hidden(listId: "l1"), ["waiting"])
        XCTAssertEqual(store.hidden(listId: "l2"), [], "another list is untouched")
        user = "u2"
        XCTAssertEqual(store.hidden(listId: "l1"), [], "another person's filter is theirs")
        user = "u1"
        let before = store.revision
        store.setHidden([], listId: "l1")
        XCTAssertEqual(store.hidden(listId: "l1"), [])
        XCTAssertGreaterThan(store.revision, before, "a change redraws what reads it")
    }

    // MARK: - The list's rows

    /// The list shows only the states picked, on top of the core's filters — and the completion
    /// filter still decides which completed tasks Done can show.
    func testADEV969_theListsRowsShowOnlyThePickedStates() async throws {
        let tasks = all
        let session = try CoreSearchFixture.session(seeding: tasks)
        let byId = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        var hidden: [String: [String]] = ["l1": showOnly(["waiting", ListStatusFilter.inboxColumnId])]
        let picked = PassthroughSubject<Void, Never>()
        let model = ListRowsModel(session: session, tasksChanged: Empty().eraseToAnyPublisher(),
                                  hiddenStatuses: { hidden[$0] ?? [] },
                                  statusFiltersChanged: picked.eraseToAnyPublisher(),
                                  tasksById: { byId })
        var list = TaskList(id: "l1", name: "l1")
        list.filterCompletion = "all"
        let query = ListRowsModel.Query(listId: "l1", list: list, subtaskDisplay: "under_parent", currentUserId: "me")

        await model.load(query)
        XCTAssertEqual(Set(model.ids(for: "l1") ?? []), ["ideas", "waiting"], "Waiting and Ideas")

        hidden["l1"] = []
        picked.send()
        try await waitFor { Set(model.ids(for: "l1") ?? []).count == 5 }
        XCTAssertEqual(Set(model.ids(for: "l1") ?? []), ["ideas", "ready", "doing", "waiting", "done"],
                       "nothing hidden: every state, asked again on the pick")

        list.filterCompletion = "incomplete"
        hidden["l1"] = showOnly([ListStatusFilter.doneColumnId])
        await model.load(.init(listId: "l1", list: list, subtaskDisplay: "under_parent", currentUserId: "me"))
        XCTAssertEqual(model.ids(for: "l1"), [], "only Done, but the list hides completed tasks: nothing")
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await _Concurrency.Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - The filter button

    func testADEV969_aStateFilterLightsTheListsFilterButton() {
        let list = TaskList(id: "l1", name: "l1")
        XCTAssertFalse(ListViewFilters.hidesTasksInList(list))
        XCTAssertTrue(ListViewFilters.hidesTasksInList(list, hiddenStatuses: ["waiting"]))
        XCTAssertTrue(ListViewFilters.hidesTasks(list, onBoard: false, hiddenStatuses: ["waiting"]))
    }
}
