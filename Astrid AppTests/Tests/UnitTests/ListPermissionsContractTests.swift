//  ListPermissionsContractTests.swift
//  The missing test for ASTRID.md §8 row 3 — task da171566 (AITD-316).
//
//  The contract: `listMembers` is the source of truth for who is on a list and what they may do.
//  The legacy `admins[]` / `members[]` arrays are NOT populated by the endpoints iOS consumes, and
//  must not be branched on. Web's `getUserRoleInList` is the canonical rule this mirrors.
//
//  That row was the only one in the §8 table with an empty Test column, which is exactly why the
//  legacy branches kept coming back: while those arrays are empty the branches are dead, so they
//  read as harmless and survive review. They stop being harmless the moment anything populates
//  them — a server change, a cached list from an older build, or an optimistic local edit — and
//  then iOS shows a roster or a mention list that disagrees with web.
//
//  Every test here therefore builds the pathological list the contract is about: legacy arrays
//  FULL, `listMembers` EMPTY. Anything that consults the legacy arrays answers differently.

import AstridCore
import XCTest
@testable import Astrid_App

final class ListPermissionsContractTests: XCTestCase {

    private func user(_ id: String) -> User {
        User(id: id, email: "\(id)@example.com", name: id, image: nil)
    }

    /// A list whose legacy arrays are populated and whose `listMembers` is empty.
    private func legacyOnlyList(ownerId: String = "owner-1") -> TaskList {
        var list = TaskList(id: "list-1", name: "Shared")
        list.ownerId = ownerId
        list.owner = user(ownerId)
        list.admins = [user("legacy-admin")]
        list.members = [user("legacy-member")]
        list.listMembers = []
        return list
    }

    // MARK: - role(for:) ignores the legacy arrays

    func testSomeoneOnlyInTheLegacyAdminsArrayHasNoRole() {
        let list = legacyOnlyList()
        XCTAssertNil(list.role(for: "legacy-admin"),
                     "admins[] is not a roster — consulting it would disagree with web")
    }

    func testSomeoneOnlyInTheLegacyMembersArrayHasNoRole() {
        XCTAssertNil(legacyOnlyList().role(for: "legacy-member"))
    }

    func testTheOwnerIsStillTheOwner() {
        // ownerId / owner are legitimate — only admins[] and members[] are the dead arrays.
        XCTAssertEqual(legacyOnlyList().role(for: "owner-1"), .owner)
    }

    func testAListMemberEntryIsWhatGrantsARole() {
        var list = legacyOnlyList()
        list.listMembers = [
            ListMember(id: "lm1", listId: "list-1", userId: "real-admin", role: "admin", user: user("real-admin")),
            ListMember(id: "lm2", listId: "list-1", userId: "real-member", role: "member", user: user("real-member")),
        ]

        XCTAssertEqual(list.role(for: "real-admin"), .admin)
        XCTAssertEqual(list.role(for: "real-member"), .member)
        XCTAssertNil(list.role(for: "legacy-admin"), "the legacy arrays stay ignored either way")
    }

    // MARK: - Everything built on role(for:) inherits the rule

    func testMembershipIgnoresTheLegacyArrays() {
        let list = legacyOnlyList()
        XCTAssertFalse(list.isMember(userId: "legacy-admin"))
        XCTAssertFalse(list.isMember(userId: "legacy-member"))
        XCTAssertTrue(list.isMember(userId: "owner-1"))
    }

    /// Moved from SharedListTests (AITD-531), whose other assertions read back what they built.
    func testListMembersOfEitherRoleAreMembers() {
        var list = legacyOnlyList()
        list.listMembers = [
            ListMember(id: "lm1", listId: "list-1", userId: "real-admin", role: "admin", user: user("real-admin")),
            ListMember(id: "lm2", listId: "list-1", userId: "real-member", role: "member", user: user("real-member")),
        ]
        XCTAssertTrue(list.isMember(userId: "owner-1"))
        XCTAssertTrue(list.isMember(userId: "real-admin"))
        XCTAssertTrue(list.isMember(userId: "real-member"))
        XCTAssertFalse(list.isMember(userId: "stranger"))
    }

    func testSettingsPermissionIgnoresTheLegacyArrays() {
        let list = legacyOnlyList()
        XCTAssertFalse(ListPermissions.canEditSettings(list, userId: "legacy-admin"),
                       "a legacy-admins entry must not unlock list settings")
        XCTAssertTrue(ListPermissions.canEditSettings(list, userId: "owner-1"))
    }

    func testDeletePermissionIgnoresTheLegacyArrays() {
        let list = legacyOnlyList()
        XCTAssertFalse(ListPermissions.canDelete(list, userId: "legacy-admin"))
        XCTAssertTrue(ListPermissions.canDelete(list, userId: "owner-1"))
    }

    func testAPublicListStillGrantsViewerRatherThanTheLegacyRole() {
        var list = legacyOnlyList()
        list.privacy = .PUBLIC
        XCTAssertEqual(list.role(for: "legacy-admin"), .viewer,
                       "a stranger and a legacy-array entry must be treated identically")
    }

    // MARK: - The mention map

    /// The popup's people are astrid-core's `mentionCandidates` since ADEV-1046; the app sends it
    /// `listMembers` only, so the legacy arrays still reach no one.
    func testTheMentionMapIgnoresTheLegacyArrays() {
        let mentionable = MentionSuggestions.rows(kind: .mention, query: "", task: nil, listId: "list-1",
                                                  tasks: [], lists: [legacyOnlyList()], agents: [], me: nil)
            .map(\.id)

        XCTAssertFalse(mentionable.contains("legacy-admin"),
                       "mentioning someone from admins[] offers a name web would not")
        XCTAssertFalse(mentionable.contains("legacy-member"))
        XCTAssertTrue(mentionable.contains("owner-1"), "the owner is still mentionable")
    }
}
