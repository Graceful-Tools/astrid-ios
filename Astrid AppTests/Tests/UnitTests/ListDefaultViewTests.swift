//  ListDefaultViewTests.swift
//  ADEV-698 — iOS and Mac render the list's shared default view (core ADEV-694).
//
//  One new control: "make this the default for everyone", for owners and admins only, decided by
//  astrid-core's `canSetDefaultView`. The existing clear control returns a person to the list's
//  default when the server knows about defaults, and clears as before when it does not.

import XCTest
@testable import Astrid_App

final class ListDefaultViewTests: XCTestCase {

    private func list(follows: Bool? = nil, members: [(String, String)] = [],
                      id: String = "l1") -> TaskList {
        var l = TaskList(id: id, name: "L", privacy: .SHARED)
        l.ownerId = "owner"
        l.listMembers = members.map {
            ListMember(id: "m-\($0.0)", listId: id, userId: $0.0, role: $0.1)
        }
        l.followsDefaultView = follows
        return l
    }

    // MARK: - Who is offered "make this the default"

    func testADEV698_ownerAndAdminAreOfferedTheAction() {
        let l = list(follows: false, members: [("admin", "admin")])
        XCTAssertTrue(ListDefaultView.offersMakeDefault(l, userId: "owner"))
        XCTAssertTrue(ListDefaultView.offersMakeDefault(l, userId: "admin"))
    }

    func testADEV698_aMemberOrStrangerIsNotOfferedTheAction() {
        let l = list(follows: false, members: [("member", "member"), ("viewer", "viewer")])
        XCTAssertFalse(ListDefaultView.offersMakeDefault(l, userId: "member"))
        XCTAssertFalse(ListDefaultView.offersMakeDefault(l, userId: "viewer"))
        XCTAssertFalse(ListDefaultView.offersMakeDefault(l, userId: "stranger"))
        XCTAssertFalse(ListDefaultView.offersMakeDefault(l, userId: nil))
    }

    /// Already looking at the default: there is nothing to make the default.
    func testADEV698_notOfferedWhileFollowingTheDefault() {
        XCTAssertFalse(ListDefaultView.offersMakeDefault(list(follows: true), userId: "owner"))
    }

    /// My Tasks and other synthesised ids have no list row to give a default to.
    func testADEV698_notOfferedOnASynthesisedList() {
        XCTAssertFalse(ListDefaultView.offersMakeDefault(list(id: "virtual:my-tasks"), userId: "owner"))
    }

    // MARK: - The clear control

    func testADEV698_clearReturnsToTheDefaultWhenTheServerKnowsDefaults() {
        XCTAssertEqual(ListDefaultView.clearAction(for: list(follows: false)), .returnToDefault)
        XCTAssertEqual(ListDefaultView.clearAction(for: list(follows: true)), .returnToDefault)
    }

    /// A server older than the default never says: clearing works exactly as it did.
    func testADEV698_clearClearsFiltersWhenTheServerIsSilent() {
        XCTAssertEqual(ListDefaultView.clearAction(for: list(follows: nil)), .clearFilters)
        XCTAssertEqual(ListDefaultView.clearAction(for: list(follows: false, id: "virtual:my-tasks")),
                       .clearFilters)
    }

    // MARK: - Wire

    func testADEV698_followsDefaultViewDecodesFromTheListPayload() throws {
        let following = try JSONDecoder().decode(
            TaskList.self, from: Data(#"{"id":"l1","name":"L","followsDefaultView":true}"#.utf8))
        XCTAssertEqual(following.followsDefaultView, true)
        let silent = try JSONDecoder().decode(TaskList.self, from: Data(#"{"id":"l1","name":"L"}"#.utf8))
        XCTAssertNil(silent.followsDefaultView)
    }
}
