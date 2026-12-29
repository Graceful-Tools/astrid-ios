import XCTest
@testable import Astrid_App

/// ADEV-963: the iPad shell must not change layout because the keyboard came up.
/// ADEV-967: a left-to-right swipe on an iPad list reveals the list picker, as it does on a phone.
final class iPadKeyboardAndSwipeTests: XCTestCase {

    // MARK: - ADEV-963

    /// Portrait 11" iPad (820 × 1180). The keyboard takes ~400pt, so the shell's reader is
    /// 820 × 780: wider than tall. Judged on that, the shell swapped to the landscape layout
    /// mid-typing, rebuilt every pane and dropped the focused field.
    func test_ADEV963_theKeyboardDoesNotTurnPortraitIntoLandscape() {
        XCTAssertFalse(iPadPaneLayout.isLandscape(width: 820, height: 780, heightIgnoringKeyboard: 1180))
    }

    func test_ADEV963_landscapeStaysLandscapeUnderTheKeyboard() {
        XCTAssertTrue(iPadPaneLayout.isLandscape(width: 1180, height: 420, heightIgnoringKeyboard: 820))
    }

    func test_ADEV963_withNoKeyboardFreeMeasureItFallsBackToTheReader() {
        XCTAssertFalse(iPadPaneLayout.isLandscape(width: 820, height: 1180, heightIgnoringKeyboard: 0))
        XCTAssertTrue(iPadPaneLayout.isLandscape(width: 1180, height: 820, heightIgnoringKeyboard: 0))
    }

    // MARK: - ADEV-963, floating keyboard (Jon's screenshot, 2026-12-19)

    /// iPad Air 11" landscape, 1180 × 820.
    private let screen = CGRect(x: 0, y: 0, width: 1180, height: 820)

    /// The floating keyboard is a ~320pt panel over the content. Every pane shrank for it.
    func test_ADEV963_theFloatingKeyboardIsFloating() {
        let floating = CGRect(x: 66, y: 314, width: 320, height: 330)
        XCTAssertTrue(iPadPaneLayout.keyboardIsFloating(frame: floating, screen: screen))
    }

    /// The full-width keyboard Jon calls perfect keeps being avoided.
    func test_ADEV963_theDockedKeyboardIsNotFloating() {
        let docked = CGRect(x: 0, y: 422, width: 1180, height: 398)
        XCTAssertFalse(iPadPaneLayout.keyboardIsFloating(frame: docked, screen: screen))
    }

    func test_ADEV963_aDismissedOrEmptyFrameIsNotFloating() {
        let offScreen = CGRect(x: 0, y: 820, width: 1180, height: 398)
        XCTAssertFalse(iPadPaneLayout.keyboardIsFloating(frame: offScreen, screen: screen))
        XCTAssertFalse(iPadPaneLayout.keyboardIsFloating(frame: .zero, screen: screen))
    }

    /// Build 1750 (Jon, 2026-12-19): floating the keyboard posts a "will hide" carrying the
    /// floating frame (logged on the 11" simulator, iPadOS 27.2). Read as "gone", it switched the
    /// floating state off and every pane shrank again.
    func test_ADEV963_aHideThatLeavesTheFloatingKeyboardUpKeepsIt() {
        let floating = CGRect(x: 437, y: 321.5, width: 334, height: 349)
        XCTAssertEqual(iPadPaneLayout.keyboardFrameAfterHide(floating, screen: screen), floating)
    }

    func test_ADEV963_aRealHideLeavesNoKeyboard() {
        let docked = CGRect(x: 0, y: 422, width: 1180, height: 398)
        let offScreen = CGRect(x: 0, y: 820, width: 1180, height: 398)
        XCTAssertNil(iPadPaneLayout.keyboardFrameAfterHide(docked, screen: screen))
        XCTAssertNil(iPadPaneLayout.keyboardFrameAfterHide(offScreen, screen: screen))
        XCTAssertNil(iPadPaneLayout.keyboardFrameAfterHide(nil, screen: screen))
    }

    /// Second pass: SwiftUI kept a docked keyboard's room after it floated, so the app keeps the
    /// room itself. A docked keyboard gets what it covers.
    func test_ADEV963_aDockedKeyboardGetsTheRoomItCovers() {
        let docked = CGRect(x: 0, y: 422, width: 1180, height: 398)
        XCTAssertEqual(iPadPaneLayout.keyboardBottomRoom(keyboardFrame: docked, window: screen,
                                                         screen: screen, windowBottomInset: 20), 398)
    }

    func test_ADEV963_aFloatingKeyboardGetsOnlyTheHomeIndicator() {
        let floating = CGRect(x: 437, y: 321.5, width: 334, height: 349)
        XCTAssertEqual(iPadPaneLayout.keyboardBottomRoom(keyboardFrame: floating, window: screen,
                                                         screen: screen, windowBottomInset: 20), 20)
    }

    /// No keyboard, or the zero-height frame iPadOS posts after floating it (logged on the 11"
    /// simulator), leaves only the home indicator: SwiftUI dropped it, the bar fell 36pt.
    func test_ADEV963_noKeyboardLeavesOnlyTheHomeIndicator() {
        let offScreen = CGRect(x: 0, y: 820, width: 1180, height: 398)
        let zeroHeight = CGRect(x: 0, y: 820, width: 1180, height: 0)
        for frame in [nil, offScreen, zeroHeight] {
            XCTAssertEqual(iPadPaneLayout.keyboardBottomRoom(keyboardFrame: frame, window: screen,
                                                             screen: screen, windowBottomInset: 20), 20)
        }
    }

    // MARK: - ADEV-1446

    private func modalHeight(window: CGFloat, keyboardRoom: CGFloat) -> CGFloat? {
        iPadPaneLayout.modalHeightAboveKeyboard(windowHeight: window, topInset: 32,
                                                keyboardRoom: keyboardRoom, windowBottomInset: 20)
    }

    /// Landscape 11" iPad: New List is 660pt tall and the keys start at 398, so it ran behind them.
    func test_ADEV1446_aModalIsHeldToTheRoomAboveALandscapeKeyboard() {
        XCTAssertEqual(modalHeight(window: 820, keyboardRoom: 422), 334)
    }

    /// Portrait has room for a 660pt form sheet, so the limit must not shrink one.
    func test_ADEV1446_aPortraitKeyboardLeavesAFormSheetItsHeight() throws {
        XCTAssertGreaterThan(try XCTUnwrap(modalHeight(window: 1180, keyboardRoom: 337)), 660)
    }

    /// `keyboardBottomRoom` answers the home indicator's inset for a floating or missing keyboard.
    func test_ADEV1446_aFloatingOrMissingKeyboardHoldsNothingBack() {
        XCTAssertNil(modalHeight(window: 820, keyboardRoom: 20))
        XCTAssertNil(modalHeight(window: 820, keyboardRoom: 0))
    }

    func test_ADEV1446_aWindowTooShortForAModalIsLeftToUIKit() {
        XCTAssertNil(modalHeight(window: 600, keyboardRoom: 422))
    }

    // MARK: - ADEV-967

    private func reveal(columns: Int, sidebarHidden: Bool = false,
                        drawerOpen: Bool = false, isLandscape: Bool = false,
                        taskOpen: Bool = false) -> iPadPaneLayout.RevealSwipe {
        iPadPaneLayout.revealSwipe(columns: columns,
                                   sidebarHidden: sidebarHidden, drawerOpen: drawerOpen,
                                   isLandscape: isLandscape, taskOpen: taskOpen)
    }

    func test_ADEV967_twoColumnsOpenTheDrawer() {
        XCTAssertEqual(reveal(columns: 2), .openDrawer)
        XCTAssertEqual(reveal(columns: 2, taskOpen: true), .openDrawer)
    }

    func test_ADEV967_twoColumnLandscapeWithATaskOpenClosesTheTaskFirst() {
        XCTAssertEqual(reveal(columns: 2, isLandscape: true, taskOpen: true), .closeTask)
    }

    func test_ADEV967_threeColumnsShowAHiddenPane() {
        XCTAssertEqual(reveal(columns: 3, sidebarHidden: true, isLandscape: true), .showPane)
    }

    func test_ADEV967_nothingToRevealDoesNothing() {
        XCTAssertEqual(reveal(columns: 3, isLandscape: true), .none)
        XCTAssertEqual(reveal(columns: 2, drawerOpen: true), .none)
    }

    /// The list's own swipe, the one that works on a phone, now works on an iPad once the shell
    /// hands it something to reveal.
    func test_ADEV967_theListSwipeWorksInTheSplitLayoutWhenTheShellCanReveal() {
        XCTAssertTrue(shouldListSwipeOpenSidebar(isSplitLayout: true, splitRevealAvailable: true,
                                                 isBoardMode: false, translationWidth: 120,
                                                 translationHeight: 10, predictedEndTranslationWidth: 120))
        XCTAssertTrue(listLeadingEdgeSwipeIsEnabled(isSplitLayout: true, splitRevealAvailable: true,
                                                    isBoardMode: false))
    }

    // MARK: - ADEV-1145

    private func hides(_ width: CGFloat, height: CGFloat = 10, predicted: CGFloat? = nil) -> Bool {
        shouldSwipeHideSidebarPane(translationWidth: width, translationHeight: height,
                                   predictedEndTranslationWidth: predicted ?? width)
    }

    func test_ADEV1145_aLeftwardSwipeHidesThePane() {
        XCTAssertTrue(hides(-120))
        XCTAssertTrue(hides(-40, predicted: -260), "a flick")
    }

    func test_ADEV1145_scrollingNudgingOrSwipingRightKeepsThePane() {
        XCTAssertFalse(hides(-120, height: 300), "scrolling the lists")
        XCTAssertFalse(hides(-120, height: -300), "scrolling the lists back")
        XCTAssertFalse(hides(-10, height: 80, predicted: -260), "a vertical flick that drifts left")
        XCTAssertFalse(hides(-40), "a nudge")
        XCTAssertFalse(hides(150))
    }

    /// The board called the hamburger's action, which hides a pane that is showing.
    func test_ADEV1145_theSplitLayoutSwipesWhatTheShellRevealsNeverTheHamburger() {
        var called: [String] = []
        let reveal = { called.append("reveal") }
        let hamburger = { called.append("hamburger") }
        sidebarSwipeAction(isSplitLayout: true, splitReveal: reveal, onOpenSidebar: hamburger)?()
        sidebarSwipeAction(isSplitLayout: false, splitReveal: reveal, onOpenSidebar: hamburger)?()
        XCTAssertEqual(called, ["reveal", "hamburger"])
        XCTAssertNil(sidebarSwipeAction(isSplitLayout: true, splitReveal: nil, onOpenSidebar: hamburger),
                     "nothing out of sight, nothing to do")
    }

    func test_ADEV1145_theStandInBoardNeedsTheUITestFlag() {
        XCTAssertTrue(UITestSession.opensProjectBoard(arguments: ["-uiTesting", "-uiTestProjectBoard"]))
        XCTAssertFalse(UITestSession.opensProjectBoard(arguments: ["-uiTestProjectBoard"]))
        XCTAssertFalse(UITestSession.opensProjectBoard(arguments: ["-uiTesting"]))
    }

    func test_ADEV1267_theStandInProjectNeedsTheUITestFlag() {
        XCTAssertTrue(UITestSession.showsSidebarProject(arguments: ["-uiTesting", "-uiTestSidebarProject"]))
        XCTAssertFalse(UITestSession.showsSidebarProject(arguments: ["-uiTestSidebarProject"]))
        XCTAssertNil(UITestSession.standInSidebarProject, "no other run shows it")
    }

    func test_ADEV967_withNothingToRevealTheSplitLayoutStaysInert() {
        XCTAssertFalse(shouldListSwipeOpenSidebar(isSplitLayout: true, splitRevealAvailable: false,
                                                  isBoardMode: false, translationWidth: 120,
                                                  translationHeight: 10, predictedEndTranslationWidth: 120))
        XCTAssertFalse(listLeadingEdgeSwipeIsEnabled(isSplitLayout: true, splitRevealAvailable: false,
                                                     isBoardMode: false))
    }
}
