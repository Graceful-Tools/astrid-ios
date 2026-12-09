import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-750: selecting several tasks by touch on iPhone/iPad. "Select" sits in the row's
/// long-press menu; while anything is selected a tap adds or removes a task, and with nothing
/// selected a tap opens the task as it always did. No new control.
final class TouchSelectionTests: XCTestCase {
    private let shown = ["a", "b", "c", "d"]

    func testADEV750_withNothingSelected_aTapOpensTheTask() {
        var s = TouchSelection()
        XCTAssertEqual(s.tap("b", displayed: shown), .open)
        XCTAssertTrue(s.ids.isEmpty)
        XCTAssertFalse(s.isActive)
    }

    func testADEV750_selectFromTheMenu_thenTapsAddAndRemove_untilEmpty() {
        var s = TouchSelection()
        s.select("b", displayed: shown)
        XCTAssertEqual(s.ids, ["b"])
        XCTAssertTrue(s.isActive)

        XCTAssertEqual(s.tap("d", displayed: shown), .toggled)
        XCTAssertEqual(s.ids, ["b", "d"])
        XCTAssertEqual(s.tap("b", displayed: shown), .toggled)
        XCTAssertEqual(s.ids, ["d"])
        XCTAssertEqual(s.tap("d", displayed: shown), .toggled)
        XCTAssertTrue(s.ids.isEmpty, "the last tap empties it")
        XCTAssertEqual(s.tap("a", displayed: shown), .open, "and taps open tasks again")
    }

    func testADEV750_deselectAllEmptiesIt() {
        var s = TouchSelection()
        s.select("a", displayed: shown)
        _ = s.tap("c", displayed: shown)
        s.clear()
        XCTAssertTrue(s.ids.isEmpty)
    }

    func testADEV750_tasksThatLeaveTheListLeaveTheSelection() {
        var s = TouchSelection()
        s.select("a", displayed: shown)
        _ = s.tap("c", displayed: shown)
        s.prune(displayed: ["c", "d"])
        XCTAssertEqual(s.ids, ["c"])
    }

    func testADEV750_theMenuOffersSelectOnAnUnselectedRow_andTheActionsOnASelectedOne() {
        var s = TouchSelection()
        XCTAssertEqual(s.menu(for: "a"), [.select])

        s.select("a", displayed: shown)
        _ = s.tap("b", displayed: shown)
        XCTAssertEqual(s.menu(for: "a"), [.complete(count: 2), .delete(count: 2), .deselectAll])
        XCTAssertEqual(s.menu(for: "c"), [.select], "an unselected row still offers Select")
    }

    @MainActor
    func testADEV750_theMenuSelects_deselects_andADeleteOfSeveralWaitsForConfirmation() {
        let rows = shown.map { TestHelpers.createTestTask(id: $0) }
        var s = TouchSelection()
        s.perform(.select, on: "a", rows: rows)
        s.perform(.select, on: "c", rows: rows)
        XCTAssertEqual(s.ids, ["a", "c"])

        s.perform(.delete(count: 2), on: "a", rows: rows)
        XCTAssertEqual(s.pendingDelete.map(\.id), ["a", "c"], "two tasks: asked first, nothing deleted yet")
        XCTAssertEqual(s.ids, ["a", "c"])

        s.perform(.deselectAll, on: "a", rows: rows)
        XCTAssertTrue(s.ids.isEmpty)
        XCTAssertTrue(s.pendingDelete.isEmpty)
    }

    func testADEV750_menuTitlesResolveInEnglish() {
        for item in [TouchSelection.MenuItem.select, .complete(count: 2), .delete(count: 2), .deselectAll] {
            let title = item.title
            XCTAssertFalse(title.hasPrefix("selection."), "\(title) must resolve to copy")
        }
        XCTAssertTrue(TouchSelection.MenuItem.complete(count: 3).title.contains("3"))
    }
}
