import XCTest
@testable import Astrid_App

/// ADEV-711: a project opens like a list of its lists' tasks (spec: astrid-web
/// `docs/specs/PROJECT_VIEW.md`, core ADEV-709). The arrangement is the core's `projectView`; these
/// hold what the app makes of its answer.
final class ProjectViewRuleTests: XCTestCase {
    private func list(_ id: String, _ name: String, project: String? = "p1") -> TaskList {
        var list = TaskList(id: id, name: name)
        list.projectId = project; list.createdAt = Date(timeIntervalSince1970: id == "web" ? 1_000 : 2_000)  // Web is the older list (ADEV-1280)
        return list
    }

    private func task(_ id: String, in lists: [TaskList]) -> Task {
        var task = TestHelpers.createTestTask(id: id, title: id)
        task.listIds = lists.map(\.id)
        task.lists = lists
        return task
    }

    private lazy var web = list("web", "Web")
    private lazy var ios = list("ios", "iOS")
    private lazy var home = list("home", "Home", project: nil)

    private var lists: [TaskList] { [web, ios, home] }

    private var tasks: [Task] {
        [task("a", in: [web]),
         task("b", in: [home, ios, web]),
         task("c", in: [ios]),
         task("elsewhere", in: [home])]
    }

    /// ADEV-711: the sidebar selects a project with an id no list can have, and reads it back.
    func testSelectionRoundTripsTheProjectId_ADEV711() {
        let selection = ProjectViewRule.selectionId(for: "p1")
        XCTAssertEqual(ProjectViewRule.projectId(fromSelection: selection), "p1")
        XCTAssertNil(ProjectViewRule.projectId(fromSelection: "web"))
        XCTAssertNil(ProjectViewRule.projectId(fromSelection: nil))
        XCTAssertNil(ProjectViewRule.projectId(fromSelection: "my-tasks"))
    }

    /// ADEV-711: on a phone the project opens as one list of every task in its lists, each once,
    /// with the automatic sort, and each row carries its lists, the project's first.
    func testAPhoneOpensOneListOfTheProjectsTasks_ADEV711() throws {
        let view = try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: lists,
                                             tasks: tasks, view: nil, customStates: nil,
                                             currentUserId: nil, wide: false, now: Date())
        XCTAssertEqual(view.viewMode, "list")
        XCTAssertNil(view.sortBy)
        XCTAssertFalse(view.grouped)
        XCTAssertEqual(view.sections.count, 1)
        XCTAssertNil(view.sections[0].listId)
        XCTAssertEqual(Set(view.sections[0].tasks.map(\.id)), ["a", "b", "c"])
        let b = try XCTUnwrap(view.sections[0].tasks.first { $0.id == "b" })
        XCTAssertEqual(b.lists?.map(\.id), ["web", "ios", "home"],
                       "chips: the project's lists first, in the project's order, then the others")
    }

    /// ADEV-711: sorted by List, one section per list, named by it, and the section's own list
    /// is not a chip.
    func testSortedByListGivesOneSectionPerList_ADEV711() throws {
        var saved = TaskList(id: "project-view", name: "")
        saved.sortBy = ProjectViewRule.listSort
        let view = try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: lists,
                                             tasks: tasks, view: saved, customStates: nil,
                                             currentUserId: nil, wide: false, now: Date())
        XCTAssertTrue(view.grouped)
        XCTAssertEqual(view.sections.map(\.listId), ["web", "ios"])
        XCTAssertEqual(view.sections.map(\.title), ["Web", "iOS"])
        XCTAssertEqual(view.sections[0].tasks.map(\.id), ["a", "b"])
        let bInIos = try XCTUnwrap(view.sections[1].tasks.first { $0.id == "b" })
        XCTAssertEqual(bInIos.lists?.map(\.id), ["web", "home"])
    }

    /// ADEV-1280 (core ADEV-1278): with no saved order, the project's lists are oldest first however
    /// they arrive, in the list view's sections and the quick-add List choices alike.
    func testWithNoSavedOrderTheListsAreOldestFirstHoweverTheyArrive_ADEV1280() throws {
        var saved = TaskList(id: "project-view", name: "")
        saved.sortBy = ProjectViewRule.listSort
        for arrival in [[web, ios, home], [home, ios, web], [ios, home, web]] {
            let view = try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: arrival,
                                                 tasks: tasks, view: saved, customStates: nil,
                                                 currentUserId: nil, wide: false, now: Date())
            XCTAssertEqual(view.sections.map(\.listId), ["web", "ios"])
            let added = try ProjectViewRule.newTask(projectId: "p1", savedListIds: nil, lists: arrival,
                                                    defaultListId: nil)
            XCTAssertEqual(added.choices, ["web", "ios"])
            XCTAssertEqual(added.listId, "web")
            XCTAssertEqual(try ProjectViewRule.newTask(projectId: "p1", savedListIds: ["ios", "web"], lists: arrival,
                                                       defaultListId: nil).choices, ["ios", "web"],
                           "an order the person saved is theirs")
        }
    }

    /// ADEV-711: a project with one list looks like that list — no sections, no chip for it.
    func testAOneListProjectDrawsNoChipForItsList_ADEV711() throws {
        let only = [web]
        let view = try ProjectViewRule.build(projectId: "p1", savedListIds: nil, lists: only,
                                             tasks: [task("a", in: [web])], view: nil,
                                             customStates: nil, currentUserId: nil, wide: true,
                                             now: Date())
        XCTAssertFalse(view.grouped)
        XCTAssertEqual(view.sections[0].tasks.first?.lists?.map(\.id), [])
    }
}
