//  ProjectSortFiltersTests.swift
//  ADEV-1440: "Enable same filter and sort in project view as in list view." A project had a sort
//  menu only, and the filters saved on the person's project view were never handed to the core.

import XCTest
import AstridCore
@testable import Astrid_App

@MainActor
final class ProjectSortFiltersTests: XCTestCase {
    private typealias ViewField = ProjectBoardRowsService.ViewField
    private typealias ViewPatch = ProjectBoardRowsService.ViewPatch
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

    private static let everyFilter: ViewPatch = [
        .filterPriority: "3", .filterAssignee: "me", .filterDueDate: "today", .filterCompletion: "all",
        .filterRepeating: "daily", .filterAssignedBy: "them", .filterInLists: "list:web",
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
    }

    /// List view and board view both narrow: the same view goes to the core for either.
    func testASavedFilterNarrowsListViewAndBoardView_ADEV1440() throws {
        let tasks = [task("urgent", priority: .high, on: ["web"]), task("quiet", on: ["ios"])]
        func ids(_ filters: ViewPatch, _ mode: String) throws -> Set<String> {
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

    /// A Mac lane is a list's own board, which the core draws without the project's filters.
    func testALaneKeepsWhatTheFiltersLeave_ADEV1440() {
        let tasks = [task("urgent", priority: .high, on: ["web"]), task("quiet", on: ["web"]),
                     task("done", priority: .high, on: ["web"], completed: true),
                     task("both", priority: .high, on: ["web", "ios"]), task("other", priority: .high, on: ["ios"])]
        func keeps(_ filters: ViewPatch) -> Set<String>? {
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

    private func projectChoices() async throws -> [ListSortFilterChoices.Field: [ListSortFilterChoices.Choice]] {
        let session = try CoreBoardFixture.session(
            lists: lists + [TaskList(id: "home", name: "Home")], projects: [Project(id: "p", name: "P")])
        var command = CoreCommand(kind: "projectViewFilterOptions")
        command.set("projectId", "p")
        command.set("wide", false)
        return ListSortFilterChoices.projectChoices(try await session.run(command, as: ListFilterOptions.self))
    }

    func testAProjectOffersAListsChoicesAndItsOwnLists_ADEV1440() async throws {
        let choices = try await projectChoices()
        let ofAList = ListSortFilterChoices.choices(for: ListFilterSettings(id: ""))

        let sorts = choices[.sortBy, default: []].map(\.value)
        XCTAssertTrue(sorts.contains(ProjectViewRule.listSort), "List sorts a project")
        XCTAssertFalse(sorts.contains("policy"), "a trade-off policy is a list's")
        XCTAssertEqual(Set(sorts).subtracting([ProjectViewRule.listSort]), Set(ofAList[.sortBy, default: []].map(\.value)))
        for field in ListSortFilterChoices.Field.allCases where field != .sortBy && field != .filterInLists {
            XCTAssertFalse(choices[field, default: []].isEmpty, field.rawValue)
            XCTAssertEqual(choices[field], ofAList[field], field.rawValue)
        }
        let named = choices[.filterInLists, default: []].filter { $0.value.hasPrefix("list:") }
        XCTAssertEqual(Set(named.map(\.label)), ["Web", "iOS"], "only the project's lists, by name")
    }

    /// The core's keys all have words in the app.
    func testEveryChoiceHasItsWords_ADEV1440() async throws {
        let choices = try await projectChoices()
        XCTAssertFalse(choices.isEmpty)
        for choice in choices.values.flatMap({ $0 }) where choice.name == nil {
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
                for (key, value) in patch { saved[keyPath: ViewField(rawValue: key)!.path] = value as? String }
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

    func testClearIsOneWriteOfEveryFilter_ADEV1440() async throws {
        let filters: Set<String> = ["filterPriority", "filterAssignee", "filterDueDate", "filterCompletion",
                                    "filterRepeating", "filterAssignedBy", "filterInLists"]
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
        await wait(for: "the second change shows") { service.views["p"]?.filterAssignee == "me" }

        server.release()
        await first
        XCTAssertEqual(service.views["p"]?.filterPriority, "3")
        XCTAssertEqual(service.views["p"]?.filterAssignee, "me", "the first answer undid the second change")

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
        await wait(for: "the second change shows") { service.views["p"]?.filterAssignee == "me" }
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

        XCTAssertEqual(service.views["p"]?.filterPriority, "3")
    }
}
