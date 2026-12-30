//  MacEmptyStateTests.swift
//  Astrid for Mac — Task 1c3562e9: branded empty-state copy per context. Since ADEV-958 an empty
//  list says astrid-core's words (`EmptyListCopy`), the same iOS says.

#if os(macOS)
import XCTest
@testable import Astrid_Mac

final class MacEmptyStateTests: XCTestCase {

    func testEveryContextHasFriendlyCopy() {
        let all: [MacEmptyCopy] = [.list(EmptyListCopy.taskList(selectedListId: "my-tasks", searchText: "", list: nil)),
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
        let words = EmptyListCopy.taskList(selectedListId: "my-tasks", searchText: "", list: nil)
        XCTAssertEqual(words, NSLocalizedString("empty.my_tasks", comment: ""))
        XCTAssertEqual(MacEmptyCopy.list(words).message, words)
        XCTAssertEqual(MacEmptyCopy.list(words).identifier, "emptyState.noTasks")
        XCTAssertNil(MacEmptyCopy.list(words).detail)
    }

    /// ADEV-1520: a search that finds nothing, and a list whose filters hide every task, say iOS's
    /// words for it.
    func testADEV1520_nothingMatchesSaysTheCoresWords() {
        let words = NSLocalizedString("empty.filtered", comment: "")
        XCTAssertNotEqual(words, "empty.filtered")
        XCTAssertEqual(MacEmptyCopy.searchNoResults.message, words)
        XCTAssertEqual(MacEmptyCopy.list("mine", in: [], myTasksId: "mine", filtered: true).message, words)
        XCTAssertEqual(MacEmptyCopy.list("mine", in: [], myTasksId: "mine", filtered: false).message,
                       NSLocalizedString("empty.my_tasks", comment: ""))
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
