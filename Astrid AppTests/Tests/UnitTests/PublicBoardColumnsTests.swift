//  PublicBoardColumnsTests.swift
//  ADEV-1349: a public board's own columns, for someone outside its project. The server sends
//  projects only to their members, so the columns arrive on the list (`boardStates`, web ADEV-1334,
//  core ADEV-1335). Asked of the pinned core, not a stub.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class PublicBoardColumnsTests: XCTestCase {

    private let states = [ProjectCustomState(role: "ready", name: "Up next", order: 0),
                          ProjectCustomState(role: "custom-review", name: "Review", order: 1)]

    private func publicList(states: [ProjectCustomState]?, id: String = "pub", updatedAt: Date? = nil) -> TaskList {
        var list = TaskList(id: id, name: "Feedback", privacy: .PUBLIC, ownerId: "them", projectId: "p9")
        list.boardStates = states
        list.updatedAt = updatedAt
        return list
    }

    private func card() -> Task {
        var task = Task(id: "t1", title: "Look at this")
        task.listIds = ["pub"]
        task.statusRole = "custom-review"
        return task
    }

    // MARK: What each surface draws without the project

    func testADEV1349_theBoardHasTheListsOwnColumnsAndTheirCards() throws {
        let session = try CoreBoardFixture.session(tasks: [card()], lists: [publicList(states: states)], projects: [])
        let columns = try CoreBoardFixture.drawn(session, listId: "pub")
        XCTAssertEqual(columns.first { $0.id == "ready" }?.name, "Up next")
        XCTAssertEqual(columns.first { $0.id == "custom-review" }?.name, "Review")
        XCTAssertEqual(columns.first { $0.id == "custom-review" }?.ids, ["t1"])
    }

    func testADEV1349_theRowsPillNamesTheColumn() {
        let pill = TaskBoardStatus.inView(card(), viewingListIds: ["pub"], lists: [publicList(states: states)], projects: [])
        XCTAssertEqual(pill?.kind, .custom)
        XCTAssertEqual(pill?.name, "Review")
    }

    func testADEV1349_theStatusesFilterOffersTheColumns() {
        let rows = ListSortFilterChoices.listRows(publicList(states: states), lists: [], projects: [], people: [],
                                                  policyStated: false)
        guard case .multi(let picker)? = rows.first(where: { $0.field == .filterHiddenStatuses })?.control else {
            return XCTFail("no Board State row")
        }
        let names = picker.toggles.map(\.label)
        XCTAssertTrue(names.contains("Up next"), "\(names)")
        XCTAssertTrue(names.contains("Review"), "\(names)")
    }

    // MARK: Where the columns come from

    /// A held project wins, even one with no columns of its own.
    func testADEV1349_aHeldProjectWinsOverTheList() {
        let list = publicList(states: states)
        XCTAssertNil(BoardColumnStates.of(projectId: "p9", projects: [Project(id: "p9", name: "Dev")], lists: [list]))
        XCTAssertEqual(BoardColumnStates.of(projectId: "p9", projects: [Project(id: "other", name: "Other")], lists: [list]),
                       states)
    }

    /// Two lists of one board: the most recently updated one that brought columns answers.
    func testADEV1349_theLatestListOfTheBoardAnswers() {
        let old = publicList(states: states, id: "old", updatedAt: Date(timeIntervalSince1970: 1))
        let latest = publicList(states: [], id: "new", updatedAt: Date(timeIntervalSince1970: 2))
        let silent = publicList(states: nil, id: "silent", updatedAt: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(BoardColumnStates.of(projectId: "p9", projects: [], lists: [latest, silent, old]), [])
        XCTAssertNil(BoardColumnStates.of(projectId: "p9", projects: [], lists: [silent]))
    }

    /// Only a public list on a board whose project is not held is read on opening.
    func testADEV1349_onlyAnOutsidersPublicBoardIsReadOnOpening() {
        let list = publicList(states: nil)
        XCTAssertTrue(BoardColumnStates.comeFromTheList(list, projects: []))
        XCTAssertFalse(BoardColumnStates.comeFromTheList(list, projects: [Project(id: "p9", name: "Dev")]))
        var privateList = list
        privateList.privacy = .PRIVATE
        XCTAssertFalse(BoardColumnStates.comeFromTheList(privateList, projects: []))
        XCTAssertFalse(BoardColumnStates.comeFromTheList(TaskList(id: "plain", name: "Plain", privacy: .PUBLIC), projects: []))
    }

    func testADEV1349_openingIsTheCoresPublicListCommand() throws {
        let sent = try JSONSerialization.jsonObject(with: Data(CoreJSON.encode(PublicListCommands.open(listId: "pub")).utf8))
        XCTAssertEqual((sent as? [String: Any])?["kind"] as? String, "publicList")
        XCTAssertEqual((sent as? [String: Any])?["listId"] as? String, "pub")
    }

    // MARK: The field

    /// Absent is not empty, and junk must not cost the list.
    func testADEV1349_boardStatesDecodeLeniently() throws {
        func decoded(_ extra: String) throws -> TaskList {
            try CoreJSON.decoder.decode(TaskList.self, from: Data(#"{ "id": "pub", "name": "Feedback"\#(extra) }"#.utf8))
        }
        XCTAssertNil(try decoded("").boardStates)
        XCTAssertEqual(try decoded(#", "boardStates": []"#).boardStates, [])
        XCTAssertEqual(try decoded(#", "boardStates": [{ "role": "custom-review", "name": "Review", "order": 1 }]"#)
            .boardStates, [states[1]])
        XCTAssertNil(try decoded(#", "boardStates": "junk""#).boardStates)
    }
}
