//  ProjectSortFiltersTests.swift
//  ADEV-1440: "Enable same filter and sort in project view as in list view." A project had a sort
//  menu only, and the filters saved on the person's project view were never handed to the core.

import XCTest
import AstridCore
@testable import Astrid_App

@MainActor
final class ProjectSortFiltersTests: XCTestCase {
    private typealias ProjectView = ProjectBoardRowsService.ProjectView

    private func list(_ id: String, _ name: String) -> TaskList {
        var list = TaskList(id: id, name: name)
        list.projectId = "p"
        return list
    }

    private func task(_ id: String, priority: Task.Priority = .none, on lists: [String],
                      completed: Bool = false) -> Task {
        var task = Task(id: id, title: id, completed: completed)
        task.priority = priority
        task.listIds = lists
        task.updatedAt = Date().addingTimeInterval(-60)
        return task
    }

    private var lists: [TaskList] { [list("web", "Web"), list("ios", "iOS")] }

    // MARK: - What the core is asked

    private static let everyFilter: SortFilterPatch = [
        .filterPriority: "3", .filterAssignee: "me", .filterDueDate: "today", .filterCompletion: "all",
        .filterRepeating: "daily", .filterAssignedBy: "them", .filterInLists: "list:web",
        .filterHiddenStatuses: "waiting,custom-qa",
    ]

    func testTheSavedViewCarriesEveryFilter_ADEV1440() {
        let view = ProjectViewRule.savedView(ProjectView(sortBy: "when").applying(Self.everyFilter), sortBy: "priority")
        XCTAssertEqual(view.sortBy, "priority", "the sort in force on this screen")
        XCTAssertEqual(view.filterPriority, "3")
        XCTAssertEqual(view.filterAssignee, "me")
        XCTAssertEqual(view.filterDueDate, "today")
        XCTAssertEqual(view.filterCompletion, "all")
        XCTAssertEqual(view.filterRepeating, "daily")
        XCTAssertEqual(view.filterAssignedBy, "them")
        XCTAssertEqual(view.filterInLists, "list:web")
        XCTAssertEqual(view.filterHiddenStatuses, "waiting,custom-qa")
    }

    /// List view and board view both narrow: the same view goes to the core for either.
    func testASavedFilterNarrowsListViewAndBoardView_ADEV1440() throws {
        let tasks = [task("urgent", priority: .high, on: ["web"]), task("quiet", on: ["ios"])]
        func ids(_ filters: SortFilterPatch, _ mode: String) throws -> Set<String> {
            let view = try ProjectViewRule.build(
                projectId: "p", savedListIds: nil, lists: lists, tasks: tasks,
                view: ProjectViewRule.savedView(ProjectView().applying(filters), sortBy: nil), viewMode: mode,
                customStates: nil, currentUserId: "me", wide: false, now: Date())
            let drawn = mode == ProjectViewMode.board ? view.columns.flatMap(\.tasks) : view.sections.flatMap(\.tasks)
            return Set(drawn.map(\.id))
        }
        for mode in [ProjectViewMode.list, ProjectViewMode.board] {
            XCTAssertEqual(try ids([:], mode), ["urgent", "quiet"], mode)
            XCTAssertEqual(try ids([.filterPriority: "3"], mode), ["urgent"], mode)
            XCTAssertEqual(try ids([.filterInLists: "list:ios"], mode), ["quiet"], mode)
        }
    }

    /// A project whose filters hide every task is not an empty project.
    func testFiltersThatHideTheWholeProjectAreKnown_ADEV1520() {
        func hides(_ tasks: [Task], _ filters: SortFilterPatch) -> Bool {
            ProjectViewRule.filtersHideEverything(
                projectId: "p", savedListIds: nil,
                view: ProjectViewRule.savedView(ProjectView().applying(filters), sortBy: "list"),
                lists: lists, tasks: tasks, currentUserId: "me", now: Date())
        }
        XCTAssertTrue(hides([task("quiet", on: ["web"])], [.filterPriority: "3"]))
        XCTAssertTrue(hides([task("quiet", on: ["web"])], [.filterCompletion: "completed"]))
        XCTAssertFalse(hides([], [.filterPriority: "3"]), "no tasks: the project's own words")
        XCTAssertFalse(hides([task("elsewhere", on: ["home"])], [.filterPriority: "3"]), "another project's task")
        XCTAssertFalse(hides([task("quiet", on: ["web"])], [:]), "no filter on")
    }

    /// A Mac lane is a list's own board, which the core draws without the project's filters.
    func testALaneKeepsWhatTheFiltersLeave_ADEV1440() {
        let tasks = [task("urgent", priority: .high, on: ["web"]), task("quiet", on: ["web"]),
                     task("done", priority: .high, on: ["web"], completed: true),
                     task("both", priority: .high, on: ["web", "ios"]), task("other", priority: .high, on: ["ios"])]
        func keeps(_ filters: SortFilterPatch) -> Set<String>? {
            ProjectViewRule.laneKeeps(
                projectId: "p", listId: "web",
                view: ProjectViewRule.savedView(ProjectView().applying(filters), sortBy: "list"),
                lists: lists, tasks: tasks, currentUserId: "me", now: Date())
        }
        XCTAssertNil(keeps([:]), "no filter: every card")
        XCTAssertNil(keeps([.filterCompletion: "incomplete"]), "a board decides completion itself")
        XCTAssertEqual(keeps([.filterPriority: "3"]), ["urgent", "done", "both"])
        XCTAssertEqual(keeps([.filterPriority: "3", .filterCompletion: "incomplete"]), ["urgent", "done", "both"])
        XCTAssertEqual(keeps([.filterInLists: "list:ios"]), ["both"])
    }

    // MARK: - What the form offers

    private func projectRows() -> [ListSortFilterChoices.Row] {
        ListSortFilterChoices.projectRows(
            projectId: "p", savedListIds: nil, view: ProjectViewRule.savedView(nil, sortBy: nil),
            lists: lists + [TaskList(id: "home", name: "Home")], projects: [Project(id: "p", name: "P")],
            people: [], wide: false)
    }

    func testAProjectOffersAListsChoicesAndItsOwnLists_ADEV1440() {
        let rows = projectRows()
        func choices(_ field: SortFilterField) -> [ListSortFilterChoices.Choice] { ListSortFilterChoices.choices(field, in: rows) }
        func ofAList(_ field: SortFilterField) -> [ListSortFilterChoices.Choice] {
            ListSortFilterChoices.choices(field, for: TaskList(id: "l", name: ""))
        }

        let sorts = choices(.sortBy).map(\.value)
        XCTAssertTrue(sorts.contains(ProjectViewRule.listSort), "List sorts a project")
        XCTAssertFalse(sorts.contains("policy"), "a trade-off policy is a list's")
        XCTAssertEqual(Set(sorts).subtracting([ProjectViewRule.listSort]), Set(ofAList(.sortBy).map(\.value)))
        for field in SortFilterField.onAList where ![.sortBy, .filterInLists, .filterHiddenStatuses].contains(field) {
            XCTAssertFalse(choices(field).isEmpty, field.rawValue)
            XCTAssertEqual(choices(field), ofAList(field), field.rawValue)
        }
        let named = choices(.filterInLists).filter { $0.value.hasPrefix("list:") }
        XCTAssertEqual(Set(named.map(\.label)), ["Web", "iOS"], "only the project's lists, by name")
    }

    /// The core's keys all have words in the app.
    func testEveryChoiceHasItsWords_ADEV1440() {
        let rows = projectRows()
        XCTAssertFalse(rows.isEmpty)
        for choice in rows.flatMap({ ListSortFilterChoices.choices($0.field, in: rows) }) where choice.name == nil {
            XCTAssertNotEqual(choice.label, choice.titleKey, "\(choice.titleKey) is not in Localizable.strings")
        }
    }

    func testWhoOffersEveryoneOnTheProjectsListsOnce_ADEV1440() {
        func member(_ id: String, _ listId: String) -> ListMember {
            ListMember(id: "m-\(id)-\(listId)", listId: listId, userId: id, role: "member", createdAt: nil,
                       updatedAt: nil, user: User(id: id, email: "\(id)@example.com", name: id, image: nil, isPending: false))
        }
        var web = list("web", "Web"), ios = list("ios", "iOS")
        web.listMembers = [member("a", "web"), member("b", "web")]
        ios.listMembers = [member("b", "ios"), member("c", "ios")]
        XCTAssertEqual(ListMemberService.people(on: [web, ios]).map(\.id), ["a", "b", "c"])
    }

    // MARK: - Board state (ADEV-1451)

    /// The saved view's board state reaches the core, narrows both views and lights the filter mark.
    func testTheSavedBoardStateNarrowsTheProjectAndCountsAsAFilter_ADEV1451() throws {
        let saved = try JSONDecoder().decode(ProjectView.self, from: Data(#"{"filterHiddenStatuses":"ready"}"#.utf8))
        let view = ProjectViewRule.savedView(saved, sortBy: nil)
        XCTAssertEqual(view.filterHiddenStatuses, "ready")
        XCTAssertTrue(ListViewFilters.hidesTasks(view, onBoard: true))
        XCTAssertTrue(ListViewFilters.hidesTasks(view, onBoard: false))

        var ready = task("ready", on: ["web"])
        ready.statusRole = "ready"
        let tasks = [ready, task("idea", on: ["ios"])]
        for mode in [ProjectViewMode.list, ProjectViewMode.board] {
            let drawn = try ProjectViewRule.build(
                projectId: "p", savedListIds: nil, lists: lists, tasks: tasks, view: view, viewMode: mode,
                customStates: nil, currentUserId: "me", wide: false, now: Date())
            let ids = mode == ProjectViewMode.board ? drawn.columns.flatMap(\.tasks) : drawn.sections.flatMap(\.tasks)
            XCTAssertEqual(ids.map(\.id), ["idea"], mode)
        }
    }

    // MARK: - Saving

    /// Keeps the view as the server does, and holds each command until told to answer.
    @MainActor
    private final class Server {
        var saved = ProjectView()
        var patches: [[String: Any]] = []
        var refuse: ((Int) -> Bool) = { _ in false }
        var holds = false
        private(set) var held: [CheckedContinuation<Void, Never>] = []

        func answer(_ command: CoreCommand) async throws -> ProjectBoardRowsService.Answer {
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any]
            var refused = false
            // A read answers what was saved when it was asked.
            var view = saved
            if let patch = json?["view"] as? [String: Any] {
                refused = refuse(patches.count)
                patches.append(patch)
            }
            if holds { await withCheckedContinuation { held.append($0) } }
            if refused { throw Refused() }
            if let patch = json?["view"] as? [String: Any] {
                for (key, value) in patch { saved[SortFilterField(rawValue: key)] = value as? String }
                view = saved
            }
            return .init(projectId: "p", savedListIds: nil, rowListIds: ["web"], candidateListIds: [],
                         canAddRow: true, view: view, fromCache: false)
        }

        /// Let the held command at `index` answer.
        func release(_ index: Int = 0) { held.remove(at: index).resume() }
    }

    private struct Refused: Error {}

    private func service(_ server: Server) -> ProjectBoardRowsService {
        ProjectBoardRowsService(run: { command in try await server.answer(command) })
    }

    private func wait(for what: String, _ met: () -> Bool) async {
        for _ in 0..<500 where !met() { try? await _Concurrency.Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(met(), what)
    }

    func testAFilterIsSavedAloneAndOffClearsIt_ADEV1440() async throws {
        let server = Server()
        let service = service(server)

        await service.save(.filterPriority, "3", projectId: "p")
        XCTAssertEqual(server.patches.last as? [String: String], ["filterPriority": "3"])
        XCTAssertEqual(service.savedView(projectId: "p", sortBy: nil).filterPriority, "3")

        await service.save(.filterPriority, "all", projectId: "p")
        XCTAssertEqual(server.patches.last?.count, 1)
        XCTAssertTrue(server.patches.last?["filterPriority"] is NSNull, "off is cleared, as web saves it")

        await service.save(.sortBy, "auto", projectId: "p")
        XCTAssertEqual(server.patches.last as? [String: String], ["sortBy": "auto"], "a sort is saved as chosen")
    }

    /// A tap on a project's Board State saves the core's own value, the board's own columns
    /// included; the last one shown again saves null; Clear drops the filter and its mark.
    func testABoardStateTapIsSavedOnTheProjectsView_ADEV1451() async throws {
        let server = Server()
        let service = service(server)
        let projects = [Project(id: "p", name: "P", customStates: [ProjectCustomState(role: "custom-qa", name: "QA")])]
        func tap(_ name: String) async throws {
            let rows = service.sortFilterRows(projectId: "p", lists: lists, projects: projects, wide: false)
            guard case .multi(let states)? = rows.first(where: { $0.field == .filterHiddenStatuses })?.control else {
                return XCTFail("no Board State row")
            }
            let toggle = try XCTUnwrap(states.toggles.first { $0.label == name })
            await service.save(.filterHiddenStatuses, toggle.value, projectId: "p")
        }
        func isFiltered() -> Bool { ListViewFilters.hidesTasks(service.savedView(projectId: "p", sortBy: nil), onBoard: true) }

        try await tap("QA")
        XCTAssertEqual(server.patches.last as? [String: String], ["filterHiddenStatuses": "custom-qa"])
        XCTAssertTrue(isFiltered())
        try await tap("QA")
        XCTAssertEqual(server.patches.last?.count, 1)
        XCTAssertTrue(server.patches.last?["filterHiddenStatuses"] is NSNull, "every state shown is null")
        XCTAssertFalse(isFiltered())

        try await tap("QA")
        await service.clearFilters(projectId: "p", keepingSort: true)
        XCTAssertNil(server.saved[.filterHiddenStatuses])
        XCTAssertFalse(isFiltered())
    }

    func testClearIsOneWriteOfEveryFilter_ADEV1440() async throws {
        let filters: Set<String> = ["filterPriority", "filterAssignee", "filterDueDate", "filterCompletion",
                                    "filterRepeating", "filterAssignedBy", "filterInLists", "filterHiddenStatuses"]
        for (keepingSort, fields) in [(true, filters), (false, filters.union(["sortBy"]))] {
            let server = Server()
            server.saved = ProjectView(viewMode: "board", sortBy: "when").applying(Self.everyFilter)
            let service = service(server)
            await service.load(projectId: "p")

            await service.clearFilters(projectId: "p", keepingSort: keepingSort)

            XCTAssertEqual(server.patches.count, 1)
            let patch = try XCTUnwrap(server.patches.last)
            XCTAssertEqual(Set(patch.keys), fields)
            XCTAssertTrue(patch.values.allSatisfy { $0 is NSNull })
            XCTAssertEqual(service.views["p"], ProjectView(viewMode: "board", sortBy: keepingSort ? "when" : nil))
        }
    }

    /// Two quick changes: the first one's answer, which knows nothing of the second, does not put
    /// the second back while it is still being saved.
    func testAQuickSecondChangeStaysOnScreenAndIsSaved_ADEV1440() async {
        let server = Server()
        server.holds = true
        let service = service(server)

        async let first: Void = service.save(.filterPriority, "3", projectId: "p")
        await wait(for: "the first save was sent") { server.held.count == 1 }
        async let second: Void = service.save(.filterAssignee, "me", projectId: "p")
        await wait(for: "the second change shows") { service.views["p"]?[.filterAssignee] == "me" }

        server.release()
        await first
        XCTAssertEqual(service.views["p"]?[.filterPriority], "3")
        XCTAssertEqual(service.views["p"]?[.filterAssignee], "me", "the first answer undid the second change")

        await wait(for: "the second save was sent") { server.held.count == 1 }
        server.release()
        await second
        XCTAssertEqual(service.views["p"], server.saved)
        XCTAssertEqual(server.saved, ProjectView().applying([.filterPriority: "3", .filterAssignee: "me"]))
    }

    /// A refused save puts back its own field only.
    func testARefusedSaveLosesNoOtherChange_ADEV1440() async {
        let server = Server()
        server.saved = ProjectView().applying([.filterDueDate: "today"])
        let service = service(server)
        await service.load(projectId: "p")
        server.holds = true
        server.refuse = { $0 == 0 }

        async let first: Void = service.save(.filterPriority, "3", projectId: "p")
        await wait(for: "the first save was sent") { server.held.count == 1 }
        async let second: Void = service.save(.filterAssignee, "me", projectId: "p")
        await wait(for: "the second change shows") { service.views["p"]?[.filterAssignee] == "me" }
        server.release()
        await first

        XCTAssertEqual(service.saveFailed, "p")
        XCTAssertEqual(service.views["p"], ProjectView().applying([.filterDueDate: "today", .filterAssignee: "me"]))
        await wait(for: "the second save was sent") { server.held.count == 1 }
        server.release()
        await second
        XCTAssertEqual(service.views["p"], ProjectView().applying([.filterDueDate: "today", .filterAssignee: "me"]))
    }

    /// Opening a project reads its view; an answer from before a change does not undo the change.
    func testAnOlderReadDoesNotUndoAChange_ADEV1440() async {
        let server = Server()
        server.holds = true
        let service = service(server)

        async let read: Void = service.load(projectId: "p")
        await wait(for: "the read was sent") { server.held.count == 1 }
        async let save: Void = service.save(.filterPriority, "3", projectId: "p")
        await wait(for: "the save was sent") { server.held.count == 2 }
        server.release(1)
        await save
        server.release()
        await read

        XCTAssertEqual(service.views["p"]?[.filterPriority], "3")
    }
}
