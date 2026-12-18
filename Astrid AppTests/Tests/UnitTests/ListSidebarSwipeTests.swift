import XCTest
@testable import Astrid_App

/// ADEV-931: a project's list view opens the sidebar on the same swipe a list's list view does.
/// Both views draw their list through `listSidebarSwipe`, and this is its one decision.
final class ListSidebarSwipeTests: XCTestCase {

    private func opens(split: Bool = false, board: Bool = false, width: CGFloat = 120,
                       height: CGFloat = 10, predicted: CGFloat = 120) -> Bool {
        shouldListSwipeOpenSidebar(isSplitLayout: split, isBoardMode: board,
                                   translationWidth: width, translationHeight: height,
                                   predictedEndTranslationWidth: predicted)
    }

    func test_ADEV931_rightwardSwipeOnAPhoneListViewOpensTheSidebar() {
        XCTAssertTrue(opens())
    }

    func test_ADEV931_aFlickPastThePredictedThresholdOpensIt() {
        XCTAssertTrue(opens(width: 40, predicted: 260))
    }

    func test_ADEV931_leftwardOrVerticalSwipesDoNot() {
        XCTAssertFalse(opens(width: -120, predicted: -120))
        XCTAssertFalse(opens(width: 90, height: 200))
        XCTAssertFalse(opens(width: 40, predicted: 60))
    }

    func test_ADEV931_theBoardOwnsItsPans() {
        XCTAssertFalse(opens(board: true), "the board's own swipe opens it at the first column")
    }

    func test_ADEV931_theSplitLayoutsContainerOwnsIt() {
        XCTAssertFalse(opens(split: true), "iPad's container gesture opens the drawer there")
    }

    func test_ADEV931_leadingEdgeRecognizerFollowsTheSameGate() {
        XCTAssertTrue(listLeadingEdgeSwipeIsEnabled(isSplitLayout: false, isBoardMode: false))
        XCTAssertFalse(listLeadingEdgeSwipeIsEnabled(isSplitLayout: true, isBoardMode: false))
        XCTAssertFalse(listLeadingEdgeSwipeIsEnabled(isSplitLayout: false, isBoardMode: true))
    }
}
