//  MacTaskDetailReadOnlyTests.swift
//  Regression guard for ADEV-1049 — "Mac task editor has no read-only mode: a viewer on a shared
//  list gets editable fields" (found in ADEV-1034).
//
//  iOS (iPhone and iPad) asks `ListPermissions.isTaskDetailReadOnly` and draws a view-only detail;
//  the Mac editor passed `isReadOnly: false` everywhere, so a viewer on a shared list got every
//  field editable and the server refused each write. The Mac now asks the same helper, and the
//  field block drops the controls iOS drops.

import XCTest
@testable import Astrid_Mac

final class MacTaskDetailReadOnlyTests: XCTestCase {

    private let myTasksId = "__mytasks__"

    private func sharedList(id: String = "shared", member: String = "m") -> TaskList {
        var list = TaskList(id: id, name: "Shared")
        list.privacy = .SHARED
        list.ownerId = "owner"
        list.listMembers = [ListMember(id: "lm", listId: id, userId: member, role: "member")]
        return list
    }

    private func task(creator: String, listIds: [String]) -> Task {
        var t = Task(id: "t-\(creator)", title: "T")
        t.creatorId = creator
        t.listIds = listIds
        return t
    }

    private func readOnly(_ task: Task, selected: String?, lists: [TaskList],
                          publicLists: [TaskList] = [], userId: String?) -> Bool {
        MacTaskDetailAccess.isReadOnly(task, selectedListId: selected, myTasksId: myTasksId,
                                       lists: lists, publicLists: publicLists, userId: userId)
    }

    // MARK: - The decision is the shared helper's

    func testADEV1049_viewerOnASharedListGetsAReadOnlyDetail() {
        let list = sharedList()
        let theirs = task(creator: "owner", listIds: [list.id])
        XCTAssertTrue(readOnly(theirs, selected: list.id, lists: [list], userId: "viewer"),
                      "no edit right on the list → the Mac detail is read-only, as on iOS")
        XCTAssertFalse(readOnly(theirs, selected: list.id, lists: [list], userId: "m"), "a member edits")
        XCTAssertFalse(readOnly(theirs, selected: list.id, lists: [list], userId: "owner"))
    }

    func testADEV1049_aTornOffWindowStillAsksTheTasksList() {
        let list = sharedList()
        let theirs = task(creator: "owner", listIds: [list.id])
        XCTAssertTrue(readOnly(theirs, selected: nil, lists: [list], userId: "viewer"),
                      "no selection: the task's own list decides")
    }

    func testADEV1049_myTasksPublicListsAndSignedOut() {
        let list = sharedList()
        let theirs = task(creator: "owner", listIds: [list.id])
        let mine = task(creator: "viewer", listIds: [list.id])
        XCTAssertFalse(readOnly(theirs, selected: myTasksId, lists: [list], userId: "viewer"),
                       "My Tasks is always editable")
        let browsed = sharedList(id: "pub", member: "x")
        XCTAssertTrue(readOnly(task(creator: "owner", listIds: ["pub"]), selected: "pub", lists: [],
                               publicLists: [browsed], userId: "viewer"),
                      "a public list you browse (featured on iOS): only your own task is editable")
        XCTAssertFalse(readOnly(task(creator: "viewer", listIds: ["pub"]), selected: "pub", lists: [],
                                publicLists: [browsed], userId: "viewer"))
        XCTAssertTrue(readOnly(mine, selected: list.id, lists: [list], userId: nil), "signed out: read-only")
    }

    // MARK: - What a read-only detail shows (iOS's TaskDetailViewNew)

    func testADEV1049_readOnlyRowsDropTheControlsIOSDrops() {
        let rows = MacTaskFields.rows(showsTitle: true, isInProject: true, isReadOnly: true,
                                      hasDueDate: false, hasDescription: false)
        XCTAssertTrue(rows.contains(.title))
        XCTAssertTrue(rows.contains(.lists), "Lists still reads, as names")
        XCTAssertFalse(rows.contains(.priority), "iOS hides priority for a reader")
        XCTAssertFalse(rows.contains(.assignee), "iOS hides Who for a reader")
        XCTAssertFalse(rows.contains(.when), "no date → no When row for a reader")
        XCTAssertFalse(rows.contains(.description), "no description → nothing to read")
        XCTAssertFalse(rows.contains(.projectState), "iOS hides the board-state chips for a reader")
        XCTAssertTrue(rows.contains(.blockers),
                      "on a board the row may still show existing blockers; it hides itself while empty")
    }

    func testADEV1049_readOnlyRowsKeepADateAndADescriptionThatExist() {
        let rows = MacTaskFields.rows(showsTitle: true, isReadOnly: true,
                                      hasDueDate: true, hasDescription: true)
        XCTAssertTrue(rows.contains(.when))
        XCTAssertTrue(rows.contains(.description))
        XCTAssertFalse(rows.contains(.blockers), "off a board there is no Waiting on row at all")
    }

    func testADEV1049_editableRowsAreUnchanged() {
        XCTAssertEqual(MacTaskFields.rows(showsTitle: true, isInProject: true, isReadOnly: false,
                                          hasDueDate: false, hasDescription: false),
                       MacTaskFields.rows(showsTitle: true, isInProject: true))
    }

    func testADEV1049_noRowIsEditableForAReader() {
        for row in MacTaskFields.rows(showsTitle: true, isInProject: true, isReadOnly: true) {
            XCTAssertFalse(MacTaskFields.isEditable(row, isReadOnly: true), "\(row) is editable for a reader")
            XCTAssertTrue(MacTaskFields.isEditable(row, isReadOnly: false))
        }
    }

    func testADEV1049_theDetailAsksTheSharedHelper() throws {
        let fields = try RepositoryLocator.source(at: "Astrid Mac/Views/MacTaskFields.swift")
        XCTAssertTrue(fields.contains("ListPermissions.isTaskDetailReadOnly("),
                      "the Mac decides read-only with its own rule instead of the shared helper")
        let detail = try RepositoryLocator.source(at: "Astrid Mac/Views/MacTaskDetailView.swift")
        XCTAssertTrue(detail.contains("isReadOnly: isReadOnly"),
                      "the detail does not pass its read-only answer to the field block")
    }
}
