//  CommentAccessTests.swift
//  Regression guard for ADEV-1045: the iOS and Mac comment menus decided Edit and Delete in Swift
//  from "is this mine", so a task's creator, its assignee and a list's managers never saw a Delete
//  the server allows them. Both menus now ask astrid-core's `commentAccess`. The expectations are
//  those of core's `contracts/fixtures/comment-access.json`.

import XCTest
@testable import Astrid_App

final class CommentAccessTests: XCTestCase {

    private func list(id: String = "l", admin: String = "boss") -> TaskList {
        var list = TestHelpers.createTestList(id: id, privacy: .SHARED, ownerId: "owner")
        list.listMembers = [(admin, "admin"), ("pal", "member")].map { userId, role in
            ListMember(id: "lm-\(userId)", listId: id, userId: userId, role: role,
                       createdAt: nil, updatedAt: nil, user: nil)
        }
        return list
    }

    private func access(_ userId: String?, author: String? = "author", task: Task?,
                        known: [TaskList]) -> CommentAccess {
        ListPermissions.commentAccess(TestHelpers.createTestComment(authorId: author), on: task,
                                      knownLists: known, userId: userId)
    }

    private var task: Task {
        TestHelpers.createTestTask(assigneeId: "assignee", creatorId: "creator", listIds: ["l"])
    }

    func testADEV1045_deleteIsOfferedToEveryoneTheServerAllows() {
        for who in ["author", "creator", "assignee", "owner", "boss"] {
            XCTAssertTrue(access(who, task: task, known: [list()]).canDelete, who)
        }
        for who in ["pal", "stranger"] {
            XCTAssertFalse(access(who, task: task, known: [list()]).canDelete, who)
        }
    }

    func testADEV1045_editIsTheAuthorsAlone() {
        XCTAssertTrue(access("author", task: task, known: [list()]).canEdit)
        for who in ["creator", "assignee", "owner", "boss", "pal", "stranger"] {
            XCTAssertFalse(access(who, task: task, known: [list()]).canEdit, who)
        }
    }

    /// The tasks endpoint may omit a list's members, so the known list's roster is read first.
    /// Every list the task is on counts, not only the first.
    func testADEV1045_everyListCountsAndTheKnownRosterWins() {
        var lean = list()
        lean.listMembers = nil
        let embedded = TestHelpers.createTestTask(creatorId: "creator", lists: [lean])
        XCTAssertTrue(access("boss", task: embedded, known: [list()]).canDelete)
        XCTAssertFalse(access("boss", task: embedded, known: []).canDelete)

        let onTwo = TestHelpers.createTestTask(creatorId: "creator", listIds: ["l", "l2"])
        XCTAssertTrue(access("other", task: onTwo, known: [list(), list(id: "l2", admin: "other")]).canDelete)
    }

    /// A task this device has not loaded still leaves you your own comments; signed out has none.
    func testADEV1045_unknownTaskAndSignedOut() {
        XCTAssertEqual(access("author", task: nil, known: []), CommentAccess(canEdit: true, canDelete: true))
        XCTAssertEqual(access("creator", task: nil, known: []), .none)
        XCTAssertEqual(access(nil, author: nil, task: task, known: [list()]), .none)
    }
}
