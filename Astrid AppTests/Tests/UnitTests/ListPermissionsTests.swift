//  ListPermissionsTests.swift
//  Regression guard for Task da56d096 — "[Mac] update the 'rename' list to 'edit', make sure it is
//  accessible to only people that can edit/rename…"
//
//  The Mac sidebar context menu gated nothing: Edit, Sharing and Delete were offered to every
//  member. Underneath, the same rule existed in three copies, and the Mac one was not equivalent —
//  it compared role strings against a separately-fetched roster while iOS asked the shared model.
//
//  Delete is deliberately a SEPARATE question from edit: deleting a shared list destroys other
//  people's work, so it stays with the owner even though an admin may change everything else.

import XCTest
@testable import Astrid_App

@MainActor final class ListPermissionsTests: XCTestCase {

    private func list(ownerId: String, members: [(String, String)] = [],
                      privacy: TaskList.Privacy = .PRIVATE) -> TaskList {
        var l = TaskList(id: "l1", name: "L", privacy: privacy)
        l.ownerId = ownerId
        l.listMembers = members.map {
            ListMember(id: "m-\($0.0)", listId: "l1", userId: $0.0, role: $0.1)
        }
        return l
    }

    // MARK: - Editing

    func testTheOwnerCanEdit() {
        XCTAssertTrue(ListPermissions.canEditSettings(list(ownerId: "u1"), userId: "u1"))
    }

    func testAnAdminCanEdit() {
        let l = list(ownerId: "u1", members: [("u2", "admin")])
        XCTAssertTrue(ListPermissions.canEditSettings(l, userId: "u2"))
    }

    /// The case the Mac menu got wrong: a plain member could see Edit, Sharing and Delete.
    func testAPlainMemberCannotEdit() {
        let l = list(ownerId: "u1", members: [("u2", "member")])
        XCTAssertFalse(ListPermissions.canEditSettings(l, userId: "u2"))
    }

    func testSomeoneWithNoRelationshipCannotEdit() {
        XCTAssertFalse(ListPermissions.canEditSettings(list(ownerId: "u1"), userId: "stranger"))
    }

    /// Being able to SEE a public list is not being able to reconfigure it.
    func testAViewerOfAPublicListCannotEdit() {
        let l = list(ownerId: "u1", privacy: .PUBLIC)
        XCTAssertFalse(ListPermissions.canEditSettings(l, userId: "stranger"))
    }

    /// Signed out is not an edge case worth a crash or a shrug — it is simply "no".
    func testNoUserCannotEdit() {
        XCTAssertFalse(ListPermissions.canEditSettings(list(ownerId: "u1"), userId: nil))
    }

    // MARK: - Opening list settings (ADEV-955)

    /// ADEV-955 item 4: `TaskListView.canShowListSettings` read the model's `isMember` rather than
    /// asking `ListPermissions`. Anyone with a role opens settings (a plain member gets Sort &
    /// Filters and Membership, to see the roster or leave). A passer-by on a public list and a
    /// signed-out user do not.
    func testADEV955AnyoneWithARoleOpensListSettings() {
        let l = list(ownerId: "u1", members: [("u2", "admin"), ("u3", "member")])
        XCTAssertTrue(ListPermissions.canOpenSettings(l, userId: "u1"))
        XCTAssertTrue(ListPermissions.canOpenSettings(l, userId: "u2"))
        XCTAssertTrue(ListPermissions.canOpenSettings(l, userId: "u3"))
        XCTAssertFalse(ListPermissions.canOpenSettings(l, userId: "stranger"))
        XCTAssertFalse(ListPermissions.canOpenSettings(list(ownerId: "u1", privacy: .PUBLIC),
                                                       userId: "stranger"))
        XCTAssertFalse(ListPermissions.canOpenSettings(l, userId: nil))
    }

    // MARK: - Messages (ADEV-1344)

    /// The server refuses a channel on someone else's copy-only list, so the apps offer none; a list
    /// everyone may add to has one for everyone.
    func testADEV1344_someoneElsesCopyOnlyListHasNoMessages_aCollaborativeOneDoes() {
        var l = list(ownerId: "u1", members: [("u2", "member"), ("u3", "viewer")], privacy: .PUBLIC)
        for type in ["copy_only", nil] {
            l.publicListType = type
            // A viewer's seat is read-only: core and web count owner, admin and member as a role.
            for person in ["stranger", "u3"] {
                XCTAssertFalse(ListPermissions.hasMessages(l, userId: person), "\(person), \(type ?? "no type")")
            }
            for person in ["u1", "u2"] {
                XCTAssertTrue(ListPermissions.hasMessages(l, userId: person), "\(person) has a role on it")
            }
        }
        l.publicListType = "collaborative"
        XCTAssertTrue(ListPermissions.hasMessages(l, userId: "stranger"))
    }

    /// A list still loading, My Tasks (no list) and a signed-out person (asked to sign in) keep theirs.
    func testADEV1344_messagesStayWhereThereIsNoListToAskOrNobodySignedIn() {
        XCTAssertTrue(ListPermissions.hasMessages(nil, userId: "u1"))
        XCTAssertTrue(ListPermissions.hasMessages(list(ownerId: "u1", privacy: .PUBLIC), userId: nil))
    }

    // MARK: - Deleting is stricter

    func testOnlyTheOwnerCanDelete() {
        let l = list(ownerId: "u1", members: [("u2", "admin"), ("u3", "member")])
        XCTAssertTrue(ListPermissions.canDelete(l, userId: "u1"))
        XCTAssertFalse(ListPermissions.canDelete(l, userId: "u2"),
                       "An admin may edit everything, but deleting destroys other people's work")
        XCTAssertFalse(ListPermissions.canDelete(l, userId: "u3"))
        XCTAssertFalse(ListPermissions.canDelete(l, userId: nil))
    }

    // MARK: - Task-level rules moved out of TaskListView (2026-09-13)

    private func list(privacy: TaskList.Privacy, publicListType: String? = nil,
                      ownerId: String = "owner", member: String? = nil) -> TaskList {
        var list = TestHelpers.createTestList(privacy: privacy, ownerId: ownerId)
        list.publicListType = publicListType
        if let member {
            list.listMembers = [ListMember(id: "lm", listId: list.id, userId: member, role: "member",
                                           createdAt: nil, updatedAt: nil, user: nil)]
        }
        return list
    }

    /// A public copy-only list takes tasks from the people who belong to it — owner, admins and
    /// members — and not from passers-by, who copy it instead. Web's answer (the permissions
    /// fixture); Apple used to refuse members too (astrid-core `docs/CONTRACTS.md` D29).
    func testCopyOnlyPublicListTakesTasksFromItsMembersNotItsViewers() {
        let list = list(privacy: .PUBLIC, member: "m")
        XCTAssertTrue(ListPermissions.canAddTasks(list, userId: "owner"))
        XCTAssertTrue(ListPermissions.canAddTasks(list, userId: "m"))
        XCTAssertFalse(ListPermissions.canAddTasks(list, userId: "viewer"))
        XCTAssertFalse(ListPermissions.canAddTasks(list, userId: nil))
    }

    func testCollaborativePublicListTakesTasksFromViewersToo() {
        let list = list(privacy: .PUBLIC, publicListType: "collaborative")
        XCTAssertTrue(ListPermissions.canAddTasks(list, userId: "anyone"),
                      "a viewer of a public list has a role and may add")
    }

    func testPrivateListTakesTasksFromMembers() {
        let list = list(privacy: .PRIVATE, member: "m")
        XCTAssertTrue(ListPermissions.canAddTasks(list, userId: "m"))
        XCTAssertFalse(ListPermissions.canAddTasks(list, userId: "stranger"))
    }

    func testReadOnlyFollowsTheSameMatrix() {
        let mine = TestHelpers.createTestTask(creatorId: "m")
        let theirs = TestHelpers.createTestTask(creatorId: "someone-else")

        let copyOnly = list(privacy: .PUBLIC, member: "m")
        XCTAssertFalse(ListPermissions.isTaskReadOnly(theirs, in: copyOnly, userId: "owner"))
        XCTAssertFalse(ListPermissions.isTaskReadOnly(mine, in: copyOnly, userId: "m"),
                       "copy-only: a member edits, as on the web (D29) — only passers-by copy")
        XCTAssertTrue(ListPermissions.isTaskReadOnly(theirs, in: copyOnly, userId: "viewer"),
                      "copy-only: a passer-by's view is read-only — copy the list to edit")

        let collaborative = list(privacy: .PUBLIC, publicListType: "collaborative")
        XCTAssertFalse(ListPermissions.isTaskReadOnly(mine, in: collaborative, userId: "m"))
        XCTAssertTrue(ListPermissions.isTaskReadOnly(theirs, in: collaborative, userId: "m"))

        let shared = list(privacy: .SHARED, member: "m")
        XCTAssertFalse(ListPermissions.isTaskReadOnly(theirs, in: shared, userId: "m"))
        XCTAssertTrue(ListPermissions.isTaskReadOnly(theirs, in: shared, userId: "stranger"))
        XCTAssertTrue(ListPermissions.isTaskReadOnly(theirs, in: shared, userId: nil))
    }

    // MARK: - ADEV-903: who owns a list is the core's answer, never filled in here

    /// ADEV-903: the Swift `temp_` owner fill-in (ADEV-881) is gone. The core names a new list's
    /// maker as owner, and adopts older ownerless ones (`LocalUserListOwnershipTests`), so a list
    /// with no owner is the core's "no" whatever its id.
    func testADEV903AnOwnerlessListIsNotFilledInHere() {
        var pending = TaskList(id: "temp_abc", name: "Groceries", privacy: .PRIVATE)
        pending.ownerId = nil
        XCTAssertFalse(ListPermissions.canAddTasks(pending, userId: "local_me"))
        var synced = TaskList(id: "l-real", name: "L", privacy: .PRIVATE)
        synced.ownerId = nil
        XCTAssertFalse(ListPermissions.canAddTasks(synced, userId: "u1"))
    }
}
