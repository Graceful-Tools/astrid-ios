import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-959 — one priority editor for every surface. Task details, the leading control's popover,
/// list defaults and quick add's sheet each drew their own four buttons (quick add a private copy,
/// the Mac a third). They are now layouts of `PriorityEditor`; these pin that each layout keeps
/// the size people already see, so sharing the view changed nothing on screen.
@MainActor
final class PriorityEditorTests: XCTestCase {

    private func size<V: View>(_ view: V, width: CGFloat = 400) -> CGSize {
        let host = UIHostingController(rootView: view.fixedSize())
        return host.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
    }

    func testADEV959OneListOfChoicesNoneThenLowToHigh() {
        XCTAssertEqual(PriorityEditor.options, [.none, .low, .medium, .high])
    }

    /// Task details: four 40pt squares, 12pt apart — what `PriorityButton` drew.
    func testADEV959TheDetailLayoutKeepsItsFortyPointSquares() {
        let layout = PriorityEditor.Layout.detail
        XCTAssertEqual(layout.buttonWidth, 40)
        XCTAssertEqual(layout.buttonHeight, 40)
        XCTAssertEqual(layout.spacing, 12)
        XCTAssertFalse(layout.fillsWidth)
        let drawn = size(PriorityEditor(selection: .medium, layout: .detail) { _ in })
        XCTAssertEqual(drawn.width, 4 * 40 + 3 * 12, accuracy: 0.5)
        XCTAssertEqual(drawn.height, 40, accuracy: 0.5)
    }

    /// Quick add: 48×44 touch targets spread across the row — what `QuickAddPriorityButton` drew.
    func testADEV959TheQuickAddLayoutKeepsItsTouchTargetsAndFillsTheRow() {
        let layout = PriorityEditor.Layout.quickAdd
        XCTAssertEqual(layout.buttonWidth, 48)
        XCTAssertEqual(layout.buttonHeight, 44)
        XCTAssertEqual(layout.spacing, 12)
        XCTAssertTrue(layout.fillsWidth)
        let host = UIHostingController(rootView: PriorityEditor(selection: .none, layout: .quickAdd) { _ in })
        let drawn = host.sizeThatFits(in: CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(drawn.width, 360, accuracy: 0.5, "The four spread across the sheet's row")
        XCTAssertEqual(drawn.height, 44, accuracy: 0.5)
    }

    /// The compact control's closed face: at least 30×28, growing with its mark (Task 42013da7).
    func testADEV959TheCompactFaceIsAtLeastThirtyByTwentyEight() {
        let layout = PriorityEditor.Layout.detailCompact
        XCTAssertTrue(layout.growsWithMark)
        for priority in PriorityEditor.options {
            let drawn = size(PriorityFace.current(priority, layout: layout))
            XCTAssertGreaterThanOrEqual(drawn.width, 30, "\(priority)")
            XCTAssertGreaterThanOrEqual(drawn.height, 28, "\(priority)")
        }
    }

    /// The compact face is filled for a set priority and outlined for none, as both platforms drew it.
    func testADEV959TheCurrentFaceIsFilledUnlessThePriorityIsNone() {
        XCTAssertFalse(PriorityFace.current(.none, layout: .detailCompact).filled)
        for priority in [Task.Priority.low, .medium, .high] {
            XCTAssertTrue(PriorityFace.current(priority, layout: .detailCompact).filled, "\(priority)")
        }
    }

    /// Each button is spoken by its name, not read out as "exclamation mark" three times.
    func testADEV959EachChoiceHasASpokenName() {
        for priority in PriorityEditor.options {
            XCTAssertFalse(priority.pickerTitle.hasPrefix("priority."), "\(priority) has no localized name")
            XCTAssertNotEqual(priority.pickerTitle, PriorityGlyph.symbol(priority))
        }
    }
}
