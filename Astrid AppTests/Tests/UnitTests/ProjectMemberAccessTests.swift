//  ProjectMemberAccessTests.swift
//  ADEV-1527 (core ADEV-1514, ADEV-1507): a project's owner and members add and edit tasks on its
//  lists with no seat of their own there. The app asked the core with the list alone, so they
//  looked like strangers: no add bar, view-only details, every bulk edit skipped.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class ProjectMemberAccessTests: XCTestCase {
    private var held: [Project] = []

    override func setUp() async throws {
        try await super.setUp()
        held = ProjectService.shared.projects
    }

    override func tearDown() async throws {
        ProjectService.shared.projects = held
        try await super.tearDown()
    }

    /// This device holds the "Launch" project, owned by `owner`, with one member.
    private func holdProject(owner: String = "someone-else", member: String) {
        ProjectService.shared.projects = [
            Project(id: "p1", name: "Launch", ownerId: owner,
                    members: [ProjectMember(id: "pm", userId: member, role: "member")]),
        ]
    }

    /// A list of that project, owned by somebody else, where "me" has no seat unless `seat` says so.
    private func list(_ id: String = "a", privacy: TaskList.Privacy = .PRIVATE, seat: String? = nil) -> TaskList {
        var list = TestHelpers.createTestList(id: id, privacy: privacy, ownerId: "someone-else")
        list.projectId = "p1"
        list.listMembers = seat.map { [ListMember(id: "m-\(id)", listId: id, userId: "me", role: $0)] }
        return list
    }

    private func mayAdd(_ list: TaskList, choosingFrom lists: [TaskList] = []) -> Bool {
        ComposerRule.mayAdd(on: list, choosingFrom: lists, currentUserId: "me", feedbackListId: nil)
    }

    /// Core fixtures `list/a-project-member-with-no-seat-may-add` and
    /// `list/a-project-member-adds-to-its-public-list-rather-than-copying`.
    func testADEV1527_aProjectsOwnerAndMembersMayAddToItsLists() {
        holdProject(member: "me")
        XCTAssertTrue(mayAdd(list()), "a member with no seat")
        XCTAssertTrue(mayAdd(list(seat: "viewer")), "the project role raises a read-only seat")
        XCTAssertTrue(mayAdd(list(privacy: .PUBLIC)), "adds to the public list rather than copying it")
        XCTAssertTrue(ListPermissions.canAddTasks(list(), userId: "me"), "the fallback agrees")
        holdProject(owner: "me", member: "them")
        XCTAssertTrue(mayAdd(list()), "the project's owner")
    }

    /// Core fixture `list/a-read-only-seat-with-no-project-role-may-not-add`.
    func testADEV1527_nobodyElseMayAdd() {
        holdProject(member: "them")
        for refused in [list(), list(seat: "viewer"), list(privacy: .PUBLIC)] {
            XCTAssertFalse(mayAdd(refused))
            XCTAssertFalse(ListPermissions.canAddTasks(refused, userId: "me"))
        }
        // In the project this person belongs to, and yet not one of its lists.
        holdProject(member: "me")
        var elsewhere = list()
        elsewhere.projectId = "p2"
        XCTAssertFalse(mayAdd(elsewhere))
    }

    /// Core fixture `project/a-project-member-with-no-seat-is-offered-its-lists`, on every surface
    /// that offers several: a project, the Mac's ⌥Space window and the share sheet.
    func testADEV1527_everySurfaceOffersTheProjectsLists() throws {
        let lists = [list("a"), list("b")]
        func offered() throws -> [[String]] {
            [try ComposerRule.ask(surface: .project, lists: lists, currentUserId: "me").listChoices.map(\.id),
             try ComposerRule.globalEntry(lists: lists, currentUserId: "me").listChoices.map(\.id),
             try ComposerRule.shareComposer(lists: lists, currentUserId: "me").lists.map(\.id)]
        }
        holdProject(member: "me")
        XCTAssertEqual(try offered(), [["a", "b"], ["a", "b"], ["a", "b"]])
        XCTAssertTrue(mayAdd(lists[0], choosingFrom: lists))
        holdProject(member: "them")
        XCTAssertEqual(try offered(), [[], [], []])
        XCTAssertFalse(mayAdd(lists[0], choosingFrom: lists))
    }

    /// Adding on a list opens the new task, so it must not open view-only; nor may a bulk edit skip it.
    func testADEV1527_aProjectMemberEditsTheProjectsTasks() {
        let tasks = ["t1", "t2"].map {
            TestHelpers.createTestTask(id: $0, creatorId: "someone-else", listIds: ["a"])
        }
        func readOnly(_ list: TaskList) -> Bool {
            ListPermissions.isTaskDetailReadOnly(tasks[0], viewing: list, knownLists: [list],
                                                 isViewingFromFeatured: false, isMyTasks: false, userId: "me")
        }
        func reached(_ list: TaskList) -> [String] {
            BulkSelection.reachable(tasks, action: .setPriority, lists: [list], userId: "me").tasks.map(\.id)
        }
        holdProject(member: "me")
        XCTAssertFalse(readOnly(list()))
        XCTAssertEqual(reached(list()), ["t1", "t2"])
        holdProject(member: "them")
        XCTAssertTrue(readOnly(list(seat: "viewer")))
        XCTAssertEqual(reached(list(seat: "viewer")), [])
    }

    /// The server decides managing a list by the list's own seats, so a project role offers none of it.
    func testADEV1527_aProjectRoleDoesNotManageTheList() {
        holdProject(owner: "me", member: "me")
        XCTAssertFalse(ListPermissions.canEditSettings(list(), userId: "me"))
        XCTAssertFalse(ListPermissions.canManageMembers(list(), userId: "me"))
        XCTAssertFalse(ListPermissions.canDelete(list(), userId: "me"))
    }
}
