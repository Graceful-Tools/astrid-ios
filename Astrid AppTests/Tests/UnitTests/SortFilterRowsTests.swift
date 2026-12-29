//  SortFilterRowsTests.swift
//  ADEV-1451 — a list's and a project's Sort & Filters draw the core's groups in the core's order,
//  Board State among them. A project had no Board State row, and a list's was written by hand.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class SortFilterRowsTests: XCTestCase {
    private typealias Rows = ListSortFilterChoices

    private let projects = [Project(id: "p", name: "P", customStates: [
        ProjectCustomState(role: "doing", name: "Building"), ProjectCustomState(role: "custom-qa", name: "QA"),
    ])]

    private func list(_ id: String, hiding: String? = nil) -> TaskList {
        var list = TaskList(id: id, name: id, projectId: "p")
        list.filterHiddenStatuses = hiding
        return list
    }

    private func listRows(hiding: String? = nil) -> [Rows.Row] {
        Rows.listRows(list("l1", hiding: hiding), lists: [], projects: projects, people: [], policyStated: false)
    }

    private func projectRows(hiding: String? = nil, people: [User] = []) -> [Rows.Row] {
        let saved = ProjectBoardRowsService.ProjectView().applying([.filterHiddenStatuses: hiding])
        return Rows.projectRows(projectId: "p", savedListIds: nil, view: ProjectViewRule.savedView(saved, sortBy: nil),
                                lists: [list("web"), list("ios")], projects: projects, people: people, wide: false)
    }

    private func boardStates(_ rows: [Rows.Row], file: StaticString = #filePath, line: UInt = #line) throws -> Rows.Multi {
        let row = try XCTUnwrap(rows.first { $0.field == .filterHiddenStatuses }, "no Board State row", file: file, line: line)
        XCTAssertEqual(row.title, NSLocalizedString("lists.board_state", comment: ""), file: file, line: line)
        XCTAssertEqual(row.accessibilityId, "boardStateFilter", file: file, line: line)
        guard case .multi(let multi) = row.control else { throw NotAMultiSelect() }
        return multi
    }
    private struct NotAMultiSelect: Error {}

    // MARK: - The rows

    func testADEV1451_aProjectHasAListsRowsInTheCoresOrder() {
        let fields: [SortFilterField] = [.filterCompletion, .filterAssignee, .filterDueDate, .filterPriority, .filterAssignedBy,
                                         .filterHiddenStatuses, .filterRepeating, .filterInLists, .sortBy]
        XCTAssertEqual(listRows().map(\.field), fields)
        XCTAssertEqual(projectRows().map(\.field), fields)
        for row in listRows() + projectRows() {
            XCTAssertNotEqual(row.title, row.titleKey, "\(row.titleKey) is not in Localizable.strings")
        }
    }

    /// The board's own columns, under its own names; a built-in one keeps the app's word.
    func testADEV1451_boardStateOffersTheProjectsOwnColumns() throws {
        for rows in [listRows(), projectRows()] {
            let states = try boardStates(rows)
            XCTAssertEqual(states.toggles.map(\.id), ["waiting", "__inbox__", "ready", "doing", "custom-qa", "__done__"])
            XCTAssertEqual(states.toggles.map(\.label),
                           [NSLocalizedString("board.status.waiting", comment: ""), NSLocalizedString("board.status.inbox", comment: ""),
                            NSLocalizedString("board.status.ready", comment: ""), "Building", "QA",
                            NSLocalizedString("board.status.done", comment: "")])
            XCTAssertTrue(states.toggles.allSatisfy(\.isShown))
            XCTAssertEqual(states.summary, NSLocalizedString("lists.board_state.all", comment: ""))
            XCTAssertNil(states.showAll, "nothing is hidden")
        }
    }

    func testADEV1451_boardStateSaysWhatIsShown() throws {
        for rows in [listRows(hiding: "waiting,__done__"), projectRows(hiding: "waiting,__done__")] {
            let states = try boardStates(rows)
            XCTAssertEqual(states.toggles.filter { !$0.isShown }.map(\.id), ["waiting", "__done__"])
            XCTAssertEqual(states.summary, String(format: NSLocalizedString("lists.board_state.shown", comment: ""), 4, 6))
            XCTAssertEqual(states.showAll, .init(label: NSLocalizedString("lists.board_state.show_all", comment: ""), value: nil))
        }
        let one = try boardStates(listRows(hiding: "waiting,__inbox__,doing,custom-qa,__done__"))
        XCTAssertEqual(one.summary, NSLocalizedString("board.status.ready", comment: ""), "the one state shown, by name")
    }

    /// A group of a kind this build does not know is left out; a filter it has never heard of is not.
    func testADEV1451_anUnknownKindIsLeftOutAndANewFilterIsARow() throws {
        let json = #"""
        {"isFiltered":false,"groups":[
          {"field":"filterMood","titleKey":"lists.all","kind":"single","picks":[
            {"field":"filterMood","value":"all","titleKey":"lists.all","isSelected":true},
            {"field":"filterMood","value":"calm","titleKey":"lists.me","isSelected":false}]},
          {"field":"filterEffort","titleKey":"lists.all","kind":"range","picks":[]}]}
        """#
        let answer = try JSONDecoder().decode(ListFilterOptions.self, from: Data(json.utf8))
        let rows = Rows.rows(answer, view: TaskList(id: "l1", name: ""))
        XCTAssertEqual(rows.map(\.field.rawValue), ["filterMood"])
        XCTAssertEqual(rows.first?.control, .single(
            choices: [.init(value: "all", titleKey: "lists.all"), .init(value: "calm", titleKey: "lists.me")],
            people: [], selected: "all"))
        XCTAssertEqual(ListViewEditor.updates([SortFilterField(rawValue: "filterMood"): "calm"]) as? [String: String],
                       ["filterMood": "calm"], "saved under the core's name")
    }

    /// The people are the shell's: after the core's choices, for Assignee and Assigned By alone.
    func testADEV1451_onlyTheTwoPeopleRowsOfferPeople() {
        let ada = User(id: "ada", email: "ada@example.com", name: "Ada", image: nil, isPending: false)
        let offering = projectRows(people: [ada]).filter {
            if case .single(_, let people, _) = $0.control { return people.map(\.label) == ["Ada"] }
            return false
        }
        XCTAssertEqual(offering.map(\.field), [.filterAssignee, .filterAssignedBy])
    }

    /// A list still names its other lists, and a person or list that is saved is what is picked.
    func testADEV1451_aListKeepsItsOwnChoices() {
        var set = TaskList(id: "l1", name: "l1")
        set.filterInLists = "list:l2"
        set.filterAssignee = "ada"
        let rows = Rows.listRows(set, lists: [set, TaskList(id: "l2", name: "Label")], projects: [], people: [], policyStated: true)
        XCTAssertEqual(Rows.choices(.filterInLists, in: rows).last?.label, "Label")
        XCTAssertEqual(Rows.choices(.sortBy, in: rows).last?.value, ListSortOptions.policy)
        for (field, value) in [(SortFilterField.filterInLists, "list:l2"), (.filterAssignee, "ada"), (.filterPriority, "all")] {
            guard case .single(_, _, let selected)? = rows.first(where: { $0.field == field })?.control else {
                return XCTFail(field.rawValue)
            }
            XCTAssertEqual(selected, value)
        }
    }

    func testADEV1451_clearingWritesEveryRow() {
        let clearing = Rows.clearing(listRows(hiding: "waiting"), keepingSort: false)
        XCTAssertEqual(Set(clearing.keys), Set(SortFilterField.onAList))
        XCTAssertEqual(clearing[.filterHiddenStatuses], .some(nil), "every state shown is null")
        XCTAssertEqual(clearing[.filterInLists], "dont_filter")
        XCTAssertNil(Rows.clearing(listRows(), keepingSort: true)[.sortBy])
        XCTAssertFalse(Rows.isFiltered(list("l1", hiding: "waiting").applying(clearing)))
    }

    // MARK: - A filter this build has no name for (ADEV-1444)

    private let mood = SortFilterField(rawValue: "filterMood")

    private func decodedList(_ fields: String) throws -> TaskList {
        try JSONDecoder().decode(TaskList.self, from: Data("{\"id\":\"l1\",\"name\":\"L\",\(fields)}".utf8))
    }

    private func encoded(_ list: TaskList) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(list)) as? [String: Any])
    }

    /// It is kept from the server's answer to what the core is asked, and shown as picked.
    func testADEV1444_aListKeepsAFilterThisBuildHasNoNameFor() throws {
        let list = try decodedList(#""filterMood":"calm","filterPriority":"3""#)
        XCTAssertEqual(list[mood], "calm")
        XCTAssertEqual(try encoded(list)["filterMood"] as? String, "calm", "the core reads the list as encoded")
        XCTAssertEqual(try encoded(list.sortAndFilters)["filterMood"] as? String, "calm")
        XCTAssertNotNil(list.applying([.filterPriority: nil])[mood], "another change leaves it")
        XCTAssertTrue(Rows.isFiltered(list), "a core that does not know it still answers")

        let json = #"""
        {"isFiltered":true,"groups":[{"field":"filterMood","titleKey":"lists.all","kind":"single","picks":[
          {"field":"filterMood","value":"all","titleKey":"lists.all","isSelected":true},
          {"field":"filterMood","value":"calm","titleKey":"lists.me","isSelected":false}]}]}
        """#
        let rows = Rows.rows(try JSONDecoder().decode(ListFilterOptions.self, from: Data(json.utf8)), view: list)
        guard case .single(_, _, let selected)? = rows.first?.control else { return XCTFail("no row") }
        XCTAssertEqual(selected, "calm")
        XCTAssertNil(try encoded(list.applying([mood: nil]))["filterMood"], "cleared")
    }

    func testADEV1444_aProjectViewKeepsAFilterThisBuildHasNoNameFor() throws {
        let saved = ProjectBoardRowsService.ProjectView().applying([mood: "calm", .viewMode: "board"])
        let view = ProjectViewRule.savedView(saved, sortBy: nil)
        XCTAssertEqual(view[mood], "calm")
        let sent = try encoded(view)
        XCTAssertEqual(sent["filterMood"] as? String, "calm")
        XCTAssertNil(sent["viewMode"], "only a filter is carried")
    }

    /// The list settings sheet sends it when it changed, and only then.
    func testADEV1444_listSettingsSendTheFilterOnlyWhenItChanged() throws {
        let list = try decodedList(#""filterMood":"calm""#)
        XCTAssertTrue(ListSettingsPayload.updates(original: list, updated: list).isEmpty)
        let changed = ListSettingsPayload.updates(original: list, updated: list.applying([mood: "busy"]))
        XCTAssertEqual(changed as? [String: String], ["filterMood": "busy"])
        XCTAssertTrue(ListSettingsPayload.updates(original: list, updated: list.applying([mood: nil]))["filterMood"] is NSNull)
    }

    /// One odd value never costs the account its lists (2026-08-29).
    func testADEV1444_aFilterThatIsNotTextIsLeftOut() throws {
        let list = try decodedList(#""filterMood":{"a":1},"filterEffort":3,"filterTone":null,"mood":"calm""#)
        XCTAssertTrue(list.otherFilters.isEmpty)
        XCTAssertEqual(Set(try encoded(list).keys), ["id", "name"])
    }

    /// `encode(to:)` is written out, so a field added to the list and forgotten there fails here.
    func testADEV1444_everyFieldOfAListIsEncoded() throws {
        let user = #"{"id":"u"}"#
        let list = try decodedList(#"""
        "color":"c","imageUrl":"i","coverImageUrl":"i","privacy":"SHARED","publicListType":"p","ownerId":"u",
        "owner":\#(user),"admins":[],"members":[],"listMembers":[],"invitations":[],"defaultAssigneeId":"u",
        "defaultAssignee":\#(user),"defaultPriority":1,"defaultRepeating":"never","defaultIsPrivate":true,
        "defaultDueDate":"none","defaultDueTime":"9","mcpEnabled":true,"mcpAccessLevel":"x","aiAstridEnabled":true,
        "preferredAiProvider":"x","fallbackAiProvider":"x","githubRepositoryId":"x","aiAgentsEnabled":["a"],
        "aiAgentConfig":{"enabledTypes":["a"]},"aiAgentConfiguredBy":"u","copyCount":1,"createdAt":1,"updatedAt":1,
        "description":"d","tasks":[],"taskCount":1,"isFavorite":true,"favoriteOrder":1,"isVirtual":true,
        "virtualListType":"x","sortBy":"auto","manualSortOrder":[],"showSubtasks":true,"supports":{},
        "backend":"x","followsDefaultView":true,"filterCompletion":"all","filterDueDate":"all",
        "filterAssignee":"all","filterAssignedBy":"all","filterRepeating":"all","filterPriority":"all",
        "filterInLists":"x","filterHiddenStatuses":"x","projectId":"p","listType":"regular","statusRole":"x",
        "statusOrder":1,"statusDescription":"x","statusCompleted":true,
        "recentlyCompletedWindow":{"kind":"since-weekday","weekday":1},"boardStates":[]
        """#)
        XCTAssertEqual(Set(try encoded(list).keys), Set(TaskList.CodingKeys.allCases.map(\.rawValue)))
        XCTAssertEqual(try JSONDecoder().decode(TaskList.self, from: JSONEncoder().encode(list)), list)
    }

    // MARK: - A list's saves

    private final class Saves {
        var sent: [[String: Any]] = []
        var held: [CheckedContinuation<Void, Never>] = []
    }

    private func wait(for what: String, _ met: () -> Bool) async {
        for _ in 0..<500 where !met() { try? await _Concurrency.Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(met(), what)
    }

    /// Two quick taps on a list's Board State: the second starts from the first, and what was
    /// changed while a save ran is sent after it (ADEV-1037).
    func testADEV1451_aListSendsOnlyWhatChangedAndLosesNoTap() async throws {
        let saves = Saves()
        var cached = list("l1")
        let editor = ListViewEditor { _, updates in
            saves.sent.append(updates)
            await withCheckedContinuation { saves.held.append($0) }
            for (key, value) in updates { cached[SortFilterField(rawValue: key)] = value as? String }
            return cached
        }
        func tap(_ id: String) throws {
            let rows = Rows.listRows(editor.view(of: cached), lists: [], projects: projects, people: [], policyStated: false)
            let toggle = try XCTUnwrap(boardStates(rows).toggles.first { $0.id == id })
            editor.write([.filterHiddenStatuses: toggle.value], listId: "l1")
        }

        try tap("waiting")
        await wait(for: "the first save was sent") { saves.held.count == 1 }
        XCTAssertEqual(saves.sent.last as? [String: String], ["filterHiddenStatuses": "waiting"])
        try tap("ready")
        editor.write([.filterPriority: "3"], listId: "l1")
        XCTAssertEqual(editor.view(of: cached).filterHiddenStatuses, "waiting,ready", "shown before it is saved")

        saves.held.removeFirst().resume()
        await wait(for: "the second save was sent") { saves.held.count == 1 }
        XCTAssertEqual(saves.sent.last as? [String: String], ["filterHiddenStatuses": "waiting,ready", "filterPriority": "3"])
        saves.held.removeFirst().resume()
        await wait(for: "both saves finished") { editor.pending.isEmpty }
        XCTAssertEqual(cached.filterHiddenStatuses, "waiting,ready")

        try tap("waiting")
        try tap("ready")
        await wait(for: "the third save was sent") { saves.held.count == 1 }
        saves.held.removeFirst().resume()
        await wait(for: "the last save was sent or folded in") { saves.held.count == 1 || editor.pending.isEmpty }
        if !saves.held.isEmpty { saves.held.removeFirst().resume() }
        await wait(for: "everything saved") { editor.pending.isEmpty }
        XCTAssertTrue(saves.sent.last?["filterHiddenStatuses"] is NSNull, "show all is sent as null")
        XCTAssertNil(cached.filterHiddenStatuses)
    }
}
