import XCTest
@testable import Astrid_App

/// ADEV-763 (follow-up to ADEV-751; spec astrid-web `docs/specs/PROJECT_VIEW.md`): a project board
/// sorted by List shows, on a phone, a section per list inside the column. A card in two lists is in
/// both sections, so the column can hold one task twice. Each slot needs its own identity, its
/// section's header on the first card, and a count of cards rather than slots.
final class BoardColumnSectionsTests: XCTestCase {
    private func task(_ id: String) -> Task { TestHelpers.createTestTask(id: id, title: id) }

    /// ADEV-763: a card in two sections gets two slots with different identities, and each
    /// section's first card carries its header.
    func testACardInTwoSectionsHasTwoSlotsAndEachSectionAHeader_ADEV763() {
        let tasks = [task("a"), task("b"), task("b"), task("c")]
        let slots = BoardColumnSections.slots(tasks: tasks, starts: [0: "Web", 2: "iOS"])
        XCTAssertEqual(slots.map(\.task.id), ["a", "b", "b", "c"])
        XCTAssertEqual(Set(slots.map(\.id)).count, 4, "every slot is its own row")
        XCTAssertEqual(slots.map(\.header), ["Web", nil, "iOS", nil])
    }

    /// ADEV-763: a column without sections keys each card by its task, as the board always has, so
    /// its drag animations and scroll-to-card keep working.
    func testAColumnWithoutSectionsKeysCardsByTask_ADEV763() {
        let slots = BoardColumnSections.slots(tasks: [task("a"), task("b")], starts: [:])
        XCTAssertEqual(slots.map(\.id), ["a", "b"])
        XCTAssertEqual(slots.map(\.header), [nil, nil])
    }

    /// ADEV-763: the column's count is its cards, not its slots.
    func testTheCountIsCardsNotSlots_ADEV763() {
        XCTAssertEqual(BoardColumnSections.cardCount([task("a"), task("b"), task("b")]), 2)
    }

    /// ADEV-763: a project column sorted by List gives its sections; a flat one gives none, so it
    /// draws as an ordinary column.
    func testAProjectColumnGivesItsSectionsAndAFlatOneNone_ADEV763() {
        let column = ProjectViewRule.BoardColumn(
            column: ProjectBoardColumn(id: "doing", name: "Doing", description: "", kind: .status),
            sections: [
                ProjectViewRule.Section(listId: "web", title: "Web", tasks: [task("a"), task("b")]),
                ProjectViewRule.Section(listId: "ios", title: "iOS", tasks: [task("b"), task("c")]),
            ])
        XCTAssertEqual(BoardColumnSections.sections(of: column)?.map(\.title), ["Web", "iOS"])
        let flat = ProjectViewRule.BoardColumn(
            column: column.column,
            sections: [ProjectViewRule.Section(listId: nil, title: nil, tasks: [task("a")])])
        XCTAssertNil(BoardColumnSections.sections(of: flat))
    }

    /// ADEV-763: flattening puts each title where its section's first card sits, after any filter
    /// (Done's window), and a section the filter empties has no header.
    func testFlatteningPlacesHeadersAfterTheFilter_ADEV763() {
        let sections = [BoardColumnSections.Section(title: "Web", tasks: [task("old"), task("a")]),
                        BoardColumnSections.Section(title: "Home", tasks: [task("old")]),
                        BoardColumnSections.Section(title: "iOS", tasks: [task("b")])]
        let all = BoardColumnSections.flatten(sections)
        XCTAssertEqual(all.tasks.map(\.id), ["old", "a", "old", "b"])
        XCTAssertEqual(all.starts, [0: "Web", 2: "Home", 3: "iOS"])
        let recent = BoardColumnSections.flatten(sections) { $0.filter { $0.id != "old" } }
        XCTAssertEqual(recent.tasks.map(\.id), ["a", "b"])
        XCTAssertEqual(recent.starts, [0: "Web", 1: "iOS"])
    }
}
