//  BoardRowsEditorTests.swift
//  ADEV-541: the board rows editor on List Settings' Project & Agents tab, iOS and Mac. What it
//  offers comes from astrid-core's `listSettings` answer (the `boardRows` row's `operations`),
//  which lists are rows from core's `projectBoardRows`, and every write is core's
//  `saveProjectBoardRows` sent through `ProjectBoardRowsService`, never the API client from a view.

import AstridCore
import XCTest
@testable import Astrid_App

final class BoardRowsEditorTests: XCTestCase {

    private func boardList() -> TaskList {
        var list = TestHelpers.createTestList()
        list.projectId = "p1"
        return list
    }

    // MARK: - Core's layout carries the editor's operations

    func testTheBoardRowsRowCarriesCoresOperations_ADEV541() {
        XCTAssertEqual(ListSettingsLayout.operations(for: boardList(), canEditSettings: true,
                                                     section: "boardRows"),
                       ["add", "reorder", "remove"])
    }

    func testNoBoardMeansNoBoardRowsOperations_ADEV541() {
        XCTAssertEqual(ListSettingsLayout.operations(for: TestHelpers.createTestList(), canEditSettings: true,
                                                     section: "boardRows"), [])
    }

    // MARK: - What each row offers

    func testRowsMoveWithinTheBoardAndMayBeRemoved_ADEV541() {
        let all = ["add", "reorder", "remove"]
        XCTAssertEqual(BoardRowsEditing.offer(for: "a", in: ["a", "b", "c"], operations: all),
                       BoardRowsEditing.Offer(moveUp: false, moveDown: true, remove: true))
        XCTAssertEqual(BoardRowsEditing.offer(for: "b", in: ["a", "b", "c"], operations: all),
                       BoardRowsEditing.Offer(moveUp: true, moveDown: true, remove: true))
        XCTAssertEqual(BoardRowsEditing.offer(for: "c", in: ["a", "b", "c"], operations: all),
                       BoardRowsEditing.Offer(moveUp: true, moveDown: false, remove: true))
    }

    func testOnlyTheOperationsCoreNamesAreOffered_ADEV541() {
        XCTAssertEqual(BoardRowsEditing.offer(for: "b", in: ["a", "b", "c"], operations: ["remove"]),
                       BoardRowsEditing.Offer(moveUp: false, moveDown: false, remove: true))
        XCTAssertTrue(BoardRowsEditing.offersAdd(operations: ["add"]))
        XCTAssertFalse(BoardRowsEditing.offersAdd(operations: ["reorder", "remove"]))
    }

    func testMovingARowSwapsItWithItsNeighbour_ADEV541() {
        XCTAssertEqual(BoardRowsEditing.moving("b", up: true, in: ["a", "b", "c"]), ["b", "a", "c"])
        XCTAssertEqual(BoardRowsEditing.moving("b", up: false, in: ["a", "b", "c"]), ["a", "c", "b"])
        XCTAssertNil(BoardRowsEditing.moving("a", up: true, in: ["a", "b"]), "the first row cannot move up")
        XCTAssertNil(BoardRowsEditing.moving("b", up: false, in: ["a", "b"]), "the last row cannot move down")
        XCTAssertNil(BoardRowsEditing.moving("x", up: true, in: ["a", "b"]))
    }

    // MARK: - The save goes to the core, in the new order

    private final class Core: @unchecked Sendable {
        var commands: [[String: Any]] = []

        func run(_ command: CoreCommand) throws -> ProjectBoardRowsService.Answer {
            let data = try JSONEncoder().encode(command)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            commands.append(json)
            let rows = json["listIds"] as? [String] ?? ["a", "b", "c"]
            return .init(projectId: "p1", savedListIds: rows, rowListIds: rows, candidateListIds: [],
                         canAddRow: true, fromCache: false)
        }
    }

    @MainActor func testMovingARowSavesTheWholeOrder_ADEV541() async throws {
        let core = Core()
        let service = ProjectBoardRowsService(run: { command in try core.run(command) })
        await service.load(projectId: "p1")

        await service.moveRow(projectId: "p1", listId: "c", up: true)

        let save = try XCTUnwrap(core.commands.last)
        XCTAssertEqual(save["kind"] as? String, "saveProjectBoardRows")
        XCTAssertEqual(save["listIds"] as? [String], ["a", "c", "b"])
        XCTAssertEqual(service.rowIds(projectId: "p1"), ["a", "c", "b"])

        let before = core.commands.count
        await service.moveRow(projectId: "p1", listId: "a", up: true)
        XCTAssertEqual(core.commands.count, before, "a move that goes nowhere sends nothing")
    }

    // MARK: - Drawn on both platforms, with localized strings

    func testTheSectionTitleIsLocalized_ADEV541() {
        for key in ["list_settings.section.board_rows", "list_settings.board_rows.footer"] {
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, "missing string for \(key)")
        }
    }

    func testBothTabsDrawTheEditor_ADEV541() throws {
        // One page for both since ADEV-1685.
        let page = try RepositoryLocator.source(at: "Astrid App/Core/Platform/ProjectAgentsPage.swift")
        XCTAssertTrue(page.contains("case \"boardRows\""))
        XCTAssertTrue(page.contains("BoardRowsEditor("))
        for tab in ["Astrid App/Views/Lists/ListProjectAgentsTab.swift", "Astrid Mac/Views/MacListSettingsWindow.swift"] {
            XCTAssertTrue(try RepositoryLocator.source(at: tab).contains("ProjectAgentsPage("), tab)
        }
    }
}
