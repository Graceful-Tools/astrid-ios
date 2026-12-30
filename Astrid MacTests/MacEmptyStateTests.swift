//  MacEmptyStateTests.swift
//  Astrid for Mac — Task 1c3562e9: branded empty-state copy per context. Since ADEV-958 an empty
//  list says astrid-core's words (`EmptyListCopy`), the same iOS says.

#if os(macOS)
import XCTest
@testable import Astrid_Mac

final class MacEmptyStateTests: XCTestCase {

    func testEveryContextHasFriendlyCopy() {
        let all: [MacEmptyCopy] = [.list(EmptyListCopy.taskList(selectedListId: "my-tasks", searchText: "", list: nil, canAdd: true)),
                                   .noListSelected, .chatEmpty, .searchNoResults, .loadFailed]
        for c in all {
            XCTAssertFalse(c.message.isEmpty)
            XCTAssertGreaterThan(c.message.count, 10, "Copy should be a friendly sentence, not a label")
        }
        // Messages are distinct per context.
        XCTAssertEqual(Set(all.map(\.message)).count, all.count)
    }

    /// ADEV-958: an empty list on the Mac says what it says on iOS — the core's answer — and keeps
    /// the identifier the UI suite finds it by.
    func testADEV958_anEmptyListSaysTheCoresWords() {
        let words = EmptyListCopy.taskList(selectedListId: "my-tasks", searchText: "", list: nil, canAdd: true)
        XCTAssertEqual(words, NSLocalizedString("empty.my_tasks", comment: ""))
        XCTAssertEqual(MacEmptyCopy.list(words).message, words)
        XCTAssertEqual(MacEmptyCopy.list(words).identifier, "emptyState.noTasks")
        XCTAssertNil(MacEmptyCopy.list(words).detail)
    }

    /// ADEV-1535: an empty list opened from a read-only seat, or a public one being browsed, does
    /// not ask for a task; a member's still does.
    func testADEV1535_anEmptyListAsksOnlyThoseWhoMayAdd() {
        func words(_ list: TaskList, mine: Bool = true) -> String {
            let opened = MacAddTaskBar.openList(list.id, lists: mine ? [list] : [], publicLists: mine ? [] : [list])
            let canAdd = MacAddTaskBar.mayAdd(to: opened, choosingFrom: [], currentUserId: "me", feedbackListId: nil)
            return MacEmptyCopy.list(list.id, list: opened, myTasksId: "my-tasks-id", canAdd: canAdd).message
        }
        func shared(seat: String) -> TaskList {
            var list = TaskList(id: "l", name: "Launch")
            list.ownerId = "owner"
            list.privacy = .SHARED
            list.listMembers = [ListMember(id: "m", listId: "l", userId: "me", role: seat)]
            return list
        }
        var recipes = TaskList(id: "p", name: "Recipes")
        recipes.ownerId = "owner"
        recipes.privacy = .PUBLIC
        let readOnly = NSLocalizedString("empty.read_only", comment: "")
        XCTAssertNotEqual(readOnly, "empty.read_only")
        XCTAssertEqual(words(shared(seat: "viewer")), readOnly)
        XCTAssertEqual(words(shared(seat: "member")), NSLocalizedString("empty.shared", comment: ""))
        XCTAssertEqual(words(recipes, mine: false), readOnly, "a public list being browsed")
        XCTAssertNil(MacAddTaskBar.openList("my-tasks-id", lists: [recipes], publicLists: []))
    }

    /// ADEV-1520: filters that hide every task, and a search that finds none, say nothing matches,
    /// as iOS does.
    func testADEV1520_hiddenTasksSayNothingMatches() {
        let words = NSLocalizedString("empty.filtered", comment: "")
        XCTAssertNotEqual(words, "empty.filtered")
        func said(filtered: Bool) -> String {
            MacEmptyCopy.list("mine", list: nil, myTasksId: "mine", canAdd: true, filtered: filtered).message
        }
        XCTAssertEqual(said(filtered: true), words)
        XCTAssertEqual(said(filtered: false), NSLocalizedString("empty.my_tasks", comment: ""))
        XCTAssertEqual(MacEmptyCopy.searchNoResults.message, words)
    }

    /// ADEV-1326: a list that could not load says iOS's words for it, not the list's own.
    func testADEV1326_aFailedLoadSaysSo() {
        XCTAssertEqual(MacEmptyCopy.loadFailed.message, NSLocalizedString("empty.load_failed", comment: ""))
        XCTAssertNotEqual(MacEmptyCopy.loadFailed.message, "empty.load_failed")
        XCTAssertEqual(MacEmptyCopy.loadFailed.identifier, "emptyState.loadFailed")
        XCTAssertNotEqual(MacEmptyCopy.loading.message, "tasks.loading")
    }
}
#endif
