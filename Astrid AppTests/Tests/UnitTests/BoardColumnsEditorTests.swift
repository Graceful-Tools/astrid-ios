//  BoardColumnsEditorTests.swift
//  ADEV-540: the board columns editor on List Settings' Project & Agents tab, iOS and Mac. What it
//  offers comes from astrid-core's `listSettings` answer (the row's `operations`), which columns
//  there are from core's `listMembers` answer (`statuses`), and every write is a core command
//  (`addBoardStatus` / `renameBoardStatus` / `reorderBoardStatus` / `removeBoardStatus`) sent
//  through `ProjectService`, never the API client from a view.

import AstridCore
import XCTest
@testable import Astrid_App

final class BoardColumnsEditorTests: XCTestCase {

    private func boardList() -> TaskList {
        var list = TestHelpers.createTestList()
        list.projectId = "p1"
        return list
    }

    private let ready = BoardColumnStatus(id: "ready", name: "Ready", isDefault: true)
    private let review = BoardColumnStatus(id: "custom-review", name: "Review", isDefault: false)
    private let qa = BoardColumnStatus(id: "custom-qa", name: "QA", isDefault: false)

    // MARK: - Core's layout carries the editor's operations

    func testTheBoardColumnsRowCarriesCoresOperations_ADEV540() {
        XCTAssertEqual(ListSettingsLayout.operations(for: boardList(), canEditSettings: true,
                                                     section: "boardColumns"),
                       ["add", "rename", "reorder", "remove"])
    }

    func testNoBoardMeansNoBoardColumnsOperations_ADEV540() {
        XCTAssertEqual(ListSettingsLayout.operations(for: TestHelpers.createTestList(), canEditSettings: true,
                                                     section: "boardColumns"), [])
    }

    // MARK: - What each row offers

    func testABuiltInColumnMayOnlyBeRenamed_ADEV540() {
        let offer = BoardColumnsEditing.offer(for: ready, in: [ready, review, qa],
                                              operations: ["add", "rename", "reorder", "remove"])
        XCTAssertEqual(offer, BoardColumnsEditing.Offer(rename: true, moveUp: false, moveDown: false, remove: false))
    }

    func testACustomColumnMovesWithinTheCustomColumnsOnly_ADEV540() {
        let all = ["add", "rename", "reorder", "remove"]
        XCTAssertEqual(BoardColumnsEditing.offer(for: review, in: [ready, review, qa], operations: all),
                       BoardColumnsEditing.Offer(rename: true, moveUp: false, moveDown: true, remove: true),
                       "the first custom column cannot move above the built-ins")
        XCTAssertEqual(BoardColumnsEditing.offer(for: qa, in: [ready, review, qa], operations: all),
                       BoardColumnsEditing.Offer(rename: true, moveUp: true, moveDown: false, remove: true))
    }

    func testOnlyTheOperationsCoreNamesAreOffered_ADEV540() {
        XCTAssertEqual(BoardColumnsEditing.offer(for: qa, in: [review, qa], operations: ["rename"]),
                       BoardColumnsEditing.Offer(rename: true, moveUp: false, moveDown: false, remove: false))
        XCTAssertTrue(BoardColumnsEditing.offersAdd(operations: ["add"]))
        XCTAssertFalse(BoardColumnsEditing.offersAdd(operations: ["rename"]))
    }

    func testANewNameIsTrimmedAndABlankOneIsNothing_ADEV540() {
        XCTAssertEqual(BoardColumnsEditing.newName("  Review "), "Review")
        XCTAssertNil(BoardColumnsEditing.newName("   "))
    }

    // MARK: - The commands, against the pinned core

    @MainActor func testStatusesAndRefusalsComeFromTheCore_ADEV540() async throws {
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var seed = CoreCommand(kind: "seedCache")
        seed.set("currentUser", User(id: "me", email: "me@astrid.cc", name: "Me", image: nil))
        var work = TaskList(id: "l1", name: "Work", ownerId: "me")
        work.projectId = "p1"
        seed.set("lists", [work])
        seed.set("projects", [Project(id: "p1", name: "Work", ownerId: "me",
                                      customStates: [ProjectCustomState(role: "custom-review", name: "Review", order: 0)])])
        struct Seeded: Decodable { let seeded: Bool }
        _ = try session.runBlocking(seed, as: Seeded.self)

        let statuses = try await session.run(ProjectService.boardStatusesCommand(listId: "l1"),
                                             as: BoardColumnStatus.Answer.self).statuses
        // The board's order (core `board::columns`), Inbox and Done left out: they are derived.
        XCTAssertEqual(statuses.map(\.id), ["waiting", "ready", "doing", "custom-review"])
        XCTAssertTrue(statuses.contains(BoardColumnStatus(id: "custom-review", name: "Review", isDefault: false)))
        XCTAssertTrue(statuses.first { $0.id == "ready" }?.isDefault ?? false)

        // Refused before any round trip, in the web's words.
        do {
            _ = try await session.run(ProjectService.addBoardStatusCommand(listId: "l1", name: "Ready"),
                                      as: BoardColumnStatus.WriteAnswer.self)
            XCTFail("a built-in name is refused")
        } catch let failure as CoreFailure {
            XCTAssertEqual(failure.message, "\"Ready\" is a built-in status")
        }
        do {
            _ = try await session.run(ProjectService.removeBoardStatusCommand(listId: "l1", role: "doing"),
                                      as: BoardColumnStatus.WriteAnswer.self)
            XCTFail("a built-in column cannot be removed")
        } catch let failure as CoreFailure {
            XCTAssertEqual(failure.message, "Built-in statuses cannot be removed")
        }
        do {
            _ = try await session.run(ProjectService.moveBoardStatusCommand(listId: "l1", role: "ready", up: true),
                                      as: BoardColumnStatus.WriteAnswer.self)
            XCTFail("a built-in column cannot move")
        } catch is CoreFailure {}
    }

    // MARK: - Drawn on both platforms, with core's strings

    func testTheSectionTitleIsLocalized_ADEV540() {
        for key in ["list_settings.section.board_columns", "list_settings.board_columns.new_placeholder",
                    "list_settings.board_columns.rename", "list_settings.board_columns.move_up",
                    "list_settings.board_columns.move_down", "list_settings.board_columns.footer"] {
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, "missing string for \(key)")
        }
    }

    func testBothTabsDrawTheEditor_ADEV540() throws {
        // One page for both since ADEV-1685.
        let page = try RepositoryLocator.source(at: "Astrid App/Core/Platform/ProjectAgentsPage.swift")
        XCTAssertTrue(page.contains("case \"boardColumns\""))
        XCTAssertTrue(page.contains("BoardColumnsEditor("))
        for tab in ["Astrid App/Views/Lists/ListProjectAgentsTab.swift", "Astrid Mac/Views/MacListSettingsWindow.swift"] {
            XCTAssertTrue(try RepositoryLocator.source(at: tab).contains("ProjectAgentsPage("), tab)
        }
    }
}
