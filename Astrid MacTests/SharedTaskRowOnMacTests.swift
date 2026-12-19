//  SharedTaskRowOnMacTests.swift
//  Astrid for Mac — ADEV-955: the iOS task row and board card compile into the Mac target, the
//  first views of that task to leave the Mac's exclusion list in `project.pbxproj`. The board
//  column (slice 13) and the project status board (slice 14) followed.

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import Astrid_Mac

@MainActor
final class SharedTaskRowOnMacTests: XCTestCase {

    private func task() -> Task {
        Task(id: "t1", title: "Shared row", description: "", creatorId: "u1",
             isAllDay: false, repeating: .never, priority: .high, isPrivate: false, completed: false)
    }

    private func laidOut<V: View>(_ view: V) -> NSSize {
        let host = NSHostingView(rootView: view.environmentObject(AuthManager.shared).frame(width: 320))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    /// The board card the iOS board draws lays out on the Mac, as the row inside card chrome.
    func testADEV955TheSharedBoardCardLaysOutOnTheMac() {
        let size = laidOut(BoardTaskCardView(task: task()))
        XCTAssertGreaterThan(size.height, 0)
    }

    /// The list row lays out on the Mac, keeping the identifier UI tests find rows by.
    func testADEV955TheSharedTaskRowLaysOutOnTheMac() {
        let size = laidOut(TaskRowView(task: task(), onToggle: {}))
        XCTAssertGreaterThanOrEqual(size.height, AstridTokens.Layout.Comfortable.rowMinHeight)
        XCTAssertEqual(TaskRowView.accessibilityIdentifier, "taskRow")
    }

    /// The iOS board column lays out on the Mac, with its cards and its add footer (ADEV-955,
    /// slice 13): the column is the next view off the Mac's exclusion list.
    func testADEV955TheSharedBoardColumnLaysOutOnTheMac() {
        let list = TaskList(id: "l1", name: "Board")
        let column = ProjectBoardColumn(id: "ready", name: "Ready", description: "", kind: .status)
        let view = BoardColumnView(column: column, tasks: [task()], selectedList: list,
                                   onDropAt: { _, _ in }, onOpenCard: { _ in },
                                   doneSince: .constant(.thisWeek))
        XCTAssertGreaterThan(laidOut(view).height, 160)
    }

    /// An empty column draws the shared empty state, which now compiles for the Mac too.
    func testADEV955AnEmptySharedColumnLaysOutOnTheMac() {
        let column = ProjectBoardColumn(id: "doing", name: "Doing", description: "", kind: .status)
        let view = BoardColumnView(column: column, tasks: [], selectedList: nil,
                                   onDropAt: { _, _ in }, doneSince: .constant(.thisWeek))
        XCTAssertGreaterThan(laidOut(view).height, 0)
        XCTAssertGreaterThan(laidOut(EmptyStateView(message: "Nothing here")).height, 0)
    }

    /// The project's status board compiles and lays out on the Mac (ADEV-955, slice 14): the
    /// next view off the Mac's exclusion list. With no list of the project, it has no board list.
    func testADEV955TheProjectStatusBoardLaysOutOnTheMac() {
        let view = ProjectStatusBoardView(projectId: "p1", listId: "l1", onTaskTap: { _ in })
        let host = NSHostingView(rootView: view.environmentObject(AuthManager.shared)
            .frame(width: 640, height: 480))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, 640)
        XCTAssertNil(ProjectStatusBoardView.boardList(openedListId: "l1", projectId: "p1", lists: []))
    }

    /// One quick changer per platform under one name: the row's popover is the Mac's here.
    func testADEV955TheRowOpensTheMacQuickChanger() {
        XCTAssertTrue(TaskQuickChanger.self == MacQuickChanger.self)
    }
}
#endif
