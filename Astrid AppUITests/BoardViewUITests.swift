import XCTest

/// Smoke UI tests for the project status board.
///
/// We deliberately stop short of asserting drag-drop reordering: SwiftUI
/// `.draggable` / `.dropDestination` is notoriously brittle under
/// XCUITest on the simulator (the drop target's hover-zone detection
/// races with autoscroll on horizontal containers). The drag-drop *logic*
/// is exhaustively covered by ProjectStatusTests' RED-GREEN unit cases
/// (the same fixtures the web's vitest suite uses) — those are the
/// real contract.
///
/// What this proves: the view-mode rotator is in the header.
///
/// `testBoardRendersForListWithProjectId` lived here and skipped on every
/// run since seeding began: the seeded "UI Test List" has no `projectId`,
/// so no board ever rendered. It returns with the E2E harness task, once a
/// project-backed list is seeded (AITD-525).
final class BoardViewUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestLaunch.makeApp()
    }

    override func tearDownWithError() throws {
        app = nil
    }


    @MainActor
    func testViewModeRotatorButtonAccessibilityLabelsExist() throws {
        app.launch()
        try UITestLaunch.skipUnlessSignedIn(app)
        // The header's view switch: a toggle naming the other view when there are two, the
        // dropdown when there are three (ADEV-1024). Found by identifier, which both forms carry:
        // the toggle's label names the view it switches to, so it changes with each tap.
        let rotator = app.buttons["taskList.viewModeRotator"].firstMatch
        XCTAssertTrue(rotator.waitForExistence(timeout: 5),
                      "The view-mode rotator should be in the header")
    }
}
