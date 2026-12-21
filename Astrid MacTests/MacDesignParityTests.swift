//  MacDesignParityTests.swift
//  ADEV-60: "do a full design review and make sure we identify and fix where new updates caused
//  interface design to diverge. iOS / mac are probably still the best." Where the Mac had its own
//  copy of a rule iOS reads from Core, or drew what iOS stopped drawing.

import XCTest
@testable import Astrid_Mac

final class MacDesignParityTests: XCTestCase {

    func testTaskRowChipsAreTheCoresAnswerAsOnIOS_ADEV60() throws {
        let source = try RepositoryLocator.source(at: "Astrid Mac/Views/MacTaskRow.swift")
        XCTAssertTrue(source.contains("chipListsForTaskRow("), "the core's listChips, not a Mac filter")
    }

    func testDoneHasNoAddATaskBarAsOnIOS_ADEV60() throws {
        // One column for the list board and the project board (ADEV-828, ADEV-955): never on Done.
        let source = try RepositoryLocator.source(at: "Astrid Mac/Views/MacBoardColumn.swift")
        XCTAssertTrue(source.contains("if MacProjectViewPlan.columnAdds(column) { footer() }"))
        XCTAssertFalse(MacProjectViewPlan.columnAdds(
            ProjectBoardColumn(id: "done", name: "Done", description: "", kind: .done)))
    }

    func testSidebarSharesFavoritesOrderAndPrivacyGlyphWithIOS_ADEV60() throws {
        let source = try RepositoryLocator.source(at: "Astrid Mac/App/MacRootView.swift")
        XCTAssertTrue(source.contains("SidebarSections.make("), "the core's sidebar answer, as on iOS (ADEV-1047)")
        XCTAssertTrue(source.contains("ListPrivacyGlyph("))
    }

    func testThePopoutArrowIsTheSharedOne_ADEV60() {
        XCTAssertEqual(MacLayout.detailArrowWidth, DetailPanelChrome.arrowWidth)
        XCTAssertEqual(MacLayout.arrowOverlap, DetailPanelChrome.arrowOverlap)
    }

    func testTheBoardColumnAddBarSaysWhatIOSSays_ADEV60() throws {
        let source = try RepositoryLocator.source(at: "Astrid Mac/Views/MacQuickAddBar.swift")
        XCTAssertTrue(source.contains("\"tasks.add_task_placeholder\""))
    }
}
