//  TaskDetailReadOnlyTests.swift
//  Regression guard for ADEV-1034 — "iPad task detail panel ignores list permissions: a viewer
//  gets an editable panel".
//
//  The iPad detail panel decided read-only with its own copy of the rule — "featured and not the
//  creator" — and never asked the list. The iPhone twin resolved the list and asked
//  `ListPermissions`. So someone with no edit right on a shared list got an editable panel on iPad
//  and a view-only one on iPhone. Both now ask `ListPermissions.isTaskDetailReadOnly`.

import XCTest
@testable import Astrid_App

final class TaskDetailReadOnlyTests: XCTestCase {

    private func sharedList(id: String = "shared", member: String = "m") -> TaskList {
        var list = TestHelpers.createTestList(id: id, privacy: .SHARED, ownerId: "owner")
        list.listMembers = [ListMember(id: "lm", listId: list.id, userId: member, role: "member",
                                       createdAt: nil, updatedAt: nil, user: nil)]
        return list
    }

    private func readOnly(_ task: Task, viewing: TaskList? = nil, known: [TaskList] = [],
                          featured: Bool = false, myTasks: Bool = false,
                          userId: String?) -> Bool {
        ListPermissions.isTaskDetailReadOnly(task, viewing: viewing, knownLists: known,
                                             isViewingFromFeatured: featured,
                                             isMyTasks: myTasks, userId: userId)
    }

    /// The bug: on a shared list, a user without edit rights opened another person's task and the
    /// iPad panel came up editable because only "featured" was checked.
    func testADEV1034_viewerOnSharedListIsReadOnly() {
        let list = sharedList()
        let theirs = TestHelpers.createTestTask(creatorId: "owner", listIds: [list.id])
        XCTAssertTrue(readOnly(theirs, viewing: list, known: [list], userId: "viewer"),
                      "no edit right on the list → the detail is read-only, iPad as on iPhone")
        XCTAssertFalse(readOnly(theirs, viewing: list, known: [list], userId: "m"),
                       "a member edits")
        XCTAssertFalse(readOnly(theirs, viewing: list, known: [list], userId: "owner"))
    }

    /// The list the user is looking at wins; then the full list this device knows (it carries the
    /// whole roster); only then the task's embedded copy, which may omit members.
    func testADEV1034_listResolutionPrefersViewingThenKnownThenEmbedded() {
        let known = sharedList(id: "k")
        var embedded = known
        embedded.listMembers = []
        let task = TestHelpers.createTestTask(creatorId: "owner", listIds: ["k"], lists: [embedded])
        XCTAssertFalse(readOnly(task, known: [known], userId: "m"),
                       "the known list's roster is the authority, not the lean embedded copy")
        XCTAssertTrue(readOnly(task, userId: "m"),
                      "with nothing else known, the embedded list decides")
        XCTAssertTrue(readOnly(task, viewing: sharedList(id: "v", member: "x"), known: [known],
                               userId: "m"),
                      "the list being viewed decides first")
    }

    /// iPhone behaviour kept: featured lists, My Tasks, no list, and signed out.
    func testADEV1034_featuredMyTasksNoListAndSignedOut() {
        let list = sharedList()
        let mine = TestHelpers.createTestTask(creatorId: "viewer", listIds: [list.id])
        let theirs = TestHelpers.createTestTask(creatorId: "owner", listIds: [list.id])

        XCTAssertTrue(readOnly(theirs, viewing: list, featured: true, userId: "m"),
                      "featured: only your own task is editable")
        XCTAssertFalse(readOnly(mine, viewing: list, featured: true, userId: "viewer"))
        XCTAssertFalse(readOnly(theirs, viewing: list, myTasks: true, userId: "viewer"),
                       "My Tasks is always editable")
        XCTAssertFalse(readOnly(TestHelpers.createTestTask(creatorId: "owner"), userId: "viewer"),
                       "no list known: editable, the server decides")
        XCTAssertTrue(readOnly(mine, viewing: list, userId: nil), "signed out: read-only")
    }
}
