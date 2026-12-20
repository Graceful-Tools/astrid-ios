//  MacAddTaskBarTests.swift
//  Astrid for Mac — Task bf998f4e: the bottom Add-task bar shows only for a real list.

#if os(macOS)
import XCTest
@testable import Astrid_Mac

final class MacAddTaskBarTests: XCTestCase {

    func testVisibleForRealList() {
        XCTAssertTrue(MacAddTaskBar.isVisible(isVirtualSelection: false, hasSelection: true))
    }

    /// My Tasks now has a quick-add too (iOS parity) — the task is created with no list and
    /// appears there because My Tasks shows what is mine or unassigned.
    func testVisibleForMyTasks() {
        XCTAssertTrue(MacAddTaskBar.isVisible(isVirtualSelection: true, hasSelection: true,
                                              isMyTasks: true))
    }

    /// Search and saved-filter lists own no real tasks, so they still have no quick-add.
    func testHiddenForSearchAndSavedFilters() {
        XCTAssertFalse(MacAddTaskBar.isVisible(isVirtualSelection: true, hasSelection: true))
    }

    func testHiddenWithNoSelection() {
        XCTAssertFalse(MacAddTaskBar.isVisible(isVirtualSelection: false, hasSelection: false))
        XCTAssertFalse(MacAddTaskBar.isVisible(isVirtualSelection: true, hasSelection: false,
                                               isMyTasks: true), "Not even My Tasks without a selection")
    }

    // MARK: - Focus (Task b71850e6)

    /// THE BUG: `addFieldFocused` was bound to the field and never set by anything, so the bar
    /// could only take focus from a direct click — "add task didn't always have a cursor prompt".
    func testTakesFocusWhenTheBarIsShownForARealList() {
        XCTAssertTrue(MacAddTaskBar.shouldTakeFocus(isVisible: true, isSearchActive: false))
    }

    /// A hidden bar must not grab the caret — there is no field on screen to put it in.
    func testDoesNotTakeFocusWhenHidden() {
        XCTAssertFalse(MacAddTaskBar.shouldTakeFocus(isVisible: false, isSearchActive: false))
    }

    /// The one case that must NOT steal focus: typing a search query has to stay in the search
    /// field. A quick-add that grabs the caret mid-search is worse than one that never focuses.
    func testDoesNotStealFocusFromSearch() {
        XCTAssertFalse(MacAddTaskBar.shouldTakeFocus(isVisible: true, isSearchActive: true),
                       "focus jumped out of the search field and into quick-add")
    }

    /// Adding several tasks in a row is the common case, so the caret stays put after a commit
    /// rather than making you click back in each time.
    func testKeepsFocusAfterAddingATask() {
        XCTAssertTrue(MacAddTaskBar.retainsFocusAfterCommit)
    }

    // MARK: - Placement (AITD-300)

    /// "[MAC] move Add a task to top of the list (not bottom)". The bar used to be the last thing
    /// in the list column, below every row; on a desktop the place you add is the top, where the
    /// eye starts and where the newest work sits. The placement is a rule so a layout refactor
    /// cannot quietly drop it back to the bottom.
    func testAITD300_QuickAddSitsAtTheTopOfTheList() {
        XCTAssertEqual(MacAddTaskBar.placement, .top)
    }

    // MARK: - ADEV-962: the core composer's gate and afterCreate

    /// A list this person may not add to has no bar, as on iOS; nothing else changes.
    func testADEV962_aListThePersonMayNotAddToHasNoBar() {
        XCTAssertFalse(MacAddTaskBar.isVisible(isVirtualSelection: false, hasSelection: true, mayAdd: false))
        XCTAssertTrue(MacAddTaskBar.isVisible(isVirtualSelection: false, hasSelection: true, mayAdd: true))
    }

    /// A Mac board column's and a project's add bar ask the composer's gate (ADEV-962): a
    /// read-only list's column has none, a project with a List row adds when any list does.
    @MainActor func testADEV962_boardAndProjectBarsAskTheComposersGate() {
        var work = TaskList(id: "a", name: "Work")
        work.ownerId = "me"
        var recipes = TaskList(id: "p", name: "Recipes")
        recipes.ownerId = "someone-else"
        recipes.privacy = .PUBLIC
        func may(_ list: TaskList?, _ choices: [TaskList] = []) -> Bool {
            MacAddTaskBar.mayAdd(to: list, choosingFrom: choices, currentUserId: "me", feedbackListId: nil)
        }
        XCTAssertTrue(may(work))
        XCTAssertFalse(may(recipes))
        XCTAssertTrue(may(recipes, [recipes, work]))
        XCTAssertFalse(may(recipes, [recipes]))
    }

    func testADEV962_theBarsSurface() {
        XCTAssertEqual(MacAddTaskBar.surface(inColumn: false, hasListChoices: false), .list)
        XCTAssertEqual(MacAddTaskBar.surface(inColumn: false, hasListChoices: true), .project)
        XCTAssertEqual(MacAddTaskBar.surface(inColumn: true, hasListChoices: false), .boardColumn)
        XCTAssertEqual(MacAddTaskBar.surface(inColumn: true, hasListChoices: true), .projectBoardColumn)
    }

    /// ⊕ opens what it added in a list and stays in a board column or a project, the core's
    /// afterCreate, as iOS's plus.
    func testADEV962_plusOpensWhereTheComposerOpens() throws {
        var work = TaskList(id: "a", name: "Work")
        work.ownerId = "me"
        var home = TaskList(id: "b", name: "Home")
        home.ownerId = "me"
        func opens(_ surface: ComposerRule.Surface) throws -> Bool {
            let lists = (surface == .project || surface == .projectBoardColumn) ? [work, home] : []
            let composer = try ComposerRule.ask(surface: surface, list: lists.isEmpty ? work : nil,
                                                lists: lists, currentUserId: "me", widthClass: .wide)
            return MacAddTaskBar.plusOpensTask(composer, on: surface)
        }
        XCTAssertTrue(try opens(.list))
        XCTAssertFalse(try opens(.boardColumn))
        XCTAssertFalse(try opens(.project))
        XCTAssertFalse(try opens(.projectBoardColumn))
        XCTAssertTrue(MacAddTaskBar.plusOpensTask(nil, on: .list), "no answer: a list still opens")
        XCTAssertFalse(MacAddTaskBar.plusOpensTask(nil, on: .boardColumn))
    }
}
#endif
