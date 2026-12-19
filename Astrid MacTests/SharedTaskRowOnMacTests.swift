//  SharedTaskRowOnMacTests.swift
//  Astrid for Mac — ADEV-955: the iOS task row and board card compile into the Mac target, the
//  first views of that task to leave the Mac's exclusion list in `project.pbxproj`.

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

    /// One quick changer per platform under one name: the row's popover is the Mac's here.
    func testADEV955TheRowOpensTheMacQuickChanger() {
        XCTAssertTrue(TaskQuickChanger.self == MacQuickChanger.self)
    }
}
#endif
