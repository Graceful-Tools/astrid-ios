//  MacBoardSelectionTests.swift
//  ADEV-749: the board half of ADEV-706 on the Mac — a card click extends the selection within its
//  column, ⌘ reaches across columns, and the card menu and a drag act on the whole selection.

#if os(macOS)
import AstridCore
import XCTest
@testable import Astrid_Mac

final class MacBoardSelectionTests: XCTestCase {
    private let ready = ["r1", "r2", "r3"]
    private let doing = ["d1", "d2"]
    private var board: [String] { ready + doing }

    private func click(_ id: String, after current: TaskSelection = .init(), shift: Bool = false,
                       command: Bool = false, column: [String]) -> MacBoardSelection.Outcome {
        MacBoardSelection.click(current: Set(current.ids), ends: current, tapped: id, shift: shift,
                                command: command, column: column, board: board)
    }

    func testADEV749_plainClickOpensTheCardAsBefore() {
        XCTAssertEqual(click("r1", column: ready), .open)
        let two = TaskSelection(ids: ["r1", "r2"], anchor: "r1", focus: "r2")
        XCTAssertEqual(click("r3", after: two, column: ready), .open,
                       "a plain click goes back to one card through the existing open path")
    }

    func testADEV749_shiftClickExtendsTheRangeWithinTheColumn() {
        let one = TaskSelection(ids: ["r1"], anchor: "r1", focus: "r1")
        guard case .select(let range) = click("r3", after: one, shift: true, column: ready) else {
            return XCTFail("Shift+click is a selection gesture")
        }
        XCTAssertEqual(Set(range.ids), ["r1", "r2", "r3"])
        XCTAssertEqual(range.focus, "r3")
    }

    func testADEV749_shiftRangeNeverLeavesTheColumn() {
        let one = TaskSelection(ids: ["r2"], anchor: "r2", focus: "r2")
        guard case .select(let next) = click("d2", after: one, shift: true, column: doing) else {
            return XCTFail("Shift+click is a selection gesture")
        }
        XCTAssertFalse(next.ids.contains("r3"), "a Shift range does not run across columns")
        XCTAssertFalse(next.ids.contains("d1") && next.ids.contains("r2") && next.ids.contains("r3"))
        XCTAssertTrue(next.ids.contains("d2"))
    }

    func testADEV749_commandClickReachesAnotherColumn() {
        let one = TaskSelection(ids: ["r1"], anchor: "r1", focus: "r1")
        guard case .select(let next) = click("d2", after: one, command: true, column: doing) else {
            return XCTFail("⌘-click is a selection gesture")
        }
        XCTAssertEqual(Set(next.ids), ["r1", "d2"])
        guard case .select(let back) = click("d2", after: next, command: true, column: doing) else {
            return XCTFail("⌘-click is a selection gesture")
        }
        XCTAssertEqual(back.ids, ["r1"], "⌘-click again takes it out")
    }

    func testADEV749_actionsOnASelectedCardReachTheWholeSelectionInBoardOrder() {
        XCTAssertEqual(MacBoardSelection.targets(of: "d1", selection: ["d1", "r2"], board: board),
                       ["r2", "d1"])
        XCTAssertEqual(MacBoardSelection.targets(of: "r3", selection: ["d1", "r2"], board: board), ["r3"],
                       "a card outside the selection acts alone")
        XCTAssertEqual(MacBoardSelection.targets(of: "r1", selection: ["r1"], board: board), ["r1"])
    }

    func testADEV749_dropPlansAsAMoveToThatColumn() {
        XCTAssertEqual(MacBoardSelection.moveAction(columnId: "waiting"),
                       .moveToColumn(waiting: true, namesCondition: false))
        XCTAssertEqual(MacBoardSelection.moveAction(columnId: "doing"),
                       .moveToColumn(waiting: false, namesCondition: false))
    }

    /// ADEV-1439: a project's list view and flat board click through the same door as a list's board.
    @MainActor
    func testADEV1439_aModifiedClickSelects_aPlainOneOpens_andNoSelectionMeansOpen() {
        var current = TaskSelection(ids: ["r1"], anchor: "r1", focus: "r1")
        var opened = 0
        func press(_ id: String, _ flags: NSEvent.ModifierFlags, selects: Bool = true) {
            MacBoardSelection.click(id, selection: Set(current.ids), ends: current, column: ready, board: board,
                                    flags: flags, onSelectionChange: selects ? { current = $0 } : nil) { opened += 1 }
        }
        press("r3", .shift)
        XCTAssertEqual(Set(current.ids), ["r1", "r2", "r3"])
        press("r2", .command)
        XCTAssertEqual(Set(current.ids), ["r1", "r3"])
        XCTAssertEqual(opened, 0)
        press("r1", [])
        XCTAssertEqual(opened, 1)
        press("r2", .command, selects: false)
        XCTAssertEqual(opened, 2, "a project's lanes keep one open card")
    }

    @MainActor
    func testADEV1439_theCardMenuActsOnTheSelectionOnlyWhenThereAreSeveral() {
        XCTAssertNil(MacBoardCard.selectionActions(on: ["r1"]) {})
        XCTAssertNotNil(MacBoardCard.selectionActions(on: ["r1", "d1"]) {})
    }

    func testADEV749_cardsShowSelectedForEveryMember() {
        XCTAssertTrue(MacBoardSelection.isSelected("r2", selection: ["r1", "r2"]))
        XCTAssertFalse(MacBoardSelection.isSelected("r3", selection: ["r1", "r2"]))
        XCTAssertEqual(MacBoardSelection.openCard(selection: ["r1"]), "r1")
        XCTAssertNil(MacBoardSelection.openCard(selection: ["r1", "r2"]),
                     "several selected open no pop-out, as in the list")
    }
}
#endif
