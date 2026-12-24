import CoreGraphics
import Foundation

/// Swift port of `hooks/use-mobile-list-swipe-gate.ts` from astrid-web.
/// Decides whether the iPhone shell's horizontal swipe gestures (open
/// sidebar on swipe-right, etc.) should fire.
///
/// Returns `false` when the board view is active so the board's column
/// carousel owns the horizontal gesture — without this gate the
/// sidebar pulls in mid-pan and the board jumps.

struct MobileListSwipeGateState: Equatable {
    var isMobile: Bool
    /// Whatever the top-level view considers the "current pane". We only
    /// fire when it equals "list". Strings keep this in sync with web.
    var mobileView: String
    var showMobileSidebar: Bool
    var isBoardMode: Bool
}

func shouldHandleMobileListSwipe(_ state: MobileListSwipeGateState) -> Bool {
    if !state.isMobile { return false }
    if state.mobileView != "list" { return false }
    if state.showMobileSidebar { return false }
    if state.isBoardMode { return false }
    return true
}

/// Inputs for the board's swipe-to-open-sidebar decision.
struct BoardSidebarSwipeState: Equatable {
    var isMobile: Bool
    /// True when the visible column is the left-most one (the virtual Inbox).
    var isAtLeftmostColumn: Bool
    var translationWidth: CGFloat
    var translationHeight: CGFloat
    var predictedEndTranslationWidth: CGFloat
}

/// A deliberate left-to-right (rightward), horizontal-dominant swipe past
/// threshold — the shell gesture used to go back / close an open task / open the
/// sidebar. Shared so iPhone and iPad use identical thresholds.
func isRightwardSwipeGesture(
    translationWidth: CGFloat,
    translationHeight: CGFloat,
    predictedEndTranslationWidth: CGFloat
) -> Bool {
    let isHorizontal = translationWidth > abs(translationHeight)
    let isRight = translationWidth > 0
    let meetsThreshold = translationWidth > AstridTokens.Gesture.swipeCommitDistance
        || predictedEndTranslationWidth > AstridTokens.Gesture.swipeCommitPredicted
    return isHorizontal && isRight && meetsThreshold
}

/// The open sidebar drawer's drag-to-close: far enough left, or flung left hard enough.
/// One rule for the phone shell and the iPad drawer layouts (ADEV-1025).
func isDrawerCloseSwipe(translationWidth: CGFloat, predictedEndTranslationWidth: CGFloat) -> Bool {
    translationWidth < -AstridTokens.Gesture.drawerCloseDistance
        || predictedEndTranslationWidth < -AstridTokens.Gesture.drawerClosePredicted
}

/// The iPad's 3-column lists pane, swiped away (ADEV-1145): a right-to-left swipe that starts on the
/// pane hides it, as far or as hard as the drawer's close. Mostly sideways, because the pane also
/// scrolls its lists up and down.
func shouldSwipeHideSidebarPane(
    translationWidth: CGFloat,
    translationHeight: CGFloat,
    predictedEndTranslationWidth: CGFloat
) -> Bool {
    guard -translationWidth > abs(translationHeight) else { return false }
    return isDrawerCloseSwipe(translationWidth: translationWidth,
                              predictedEndTranslationWidth: predictedEndTranslationWidth)
}

/// What an opening swipe calls, one answer for a list and a board (ADEV-1145): on a phone the
/// screen's own action, which opens the sidebar; in the split layout what the shell can reveal, nil
/// when nothing is out of sight. Never the hamburger's action there: it TOGGLES the 3-column pane,
/// so a board that called it hid the pane that was showing.
func sidebarSwipeAction(isSplitLayout: Bool, splitReveal: (() -> Void)?,
                        onOpenSidebar: (() -> Void)?) -> (() -> Void)? {
    isSplitLayout ? splitReveal : onOpenSidebar
}

/// How far in from the screen's leading edge a swipe still counts as "back" over a
/// sideways-scrolling grid (AITD-595, as web's edge swipe).
let taskPanelEdgeSwipeWidth = CGFloat(AstridTokens.Gesture.edgeZone)

/// The swipe-to-close of the iPad's trailing panes, the open task (AITD-594) and the messages
/// (ADEV-1183). A swipe that starts on content
/// that scrolls sideways, a decision matrix, scrolls it instead of closing the pane —
/// unless it starts at the screen's leading edge, which is always back (AITD-595).
/// `regions` are those frames in the gesture's (global) coordinate space.
func shouldSwipeCloseTrailingPane(
    start: CGPoint,
    sidewaysScrollRegions regions: [CGRect],
    translationWidth: CGFloat,
    translationHeight: CGFloat,
    predictedEndTranslationWidth: CGFloat
) -> Bool {
    let fromEdge = start.x <= taskPanelEdgeSwipeWidth
    guard fromEdge || !regions.contains(where: { $0.contains(start) }) else { return false }
    return isRightwardSwipeGesture(
        translationWidth: translationWidth,
        translationHeight: translationHeight,
        predictedEndTranslationWidth: predictedEndTranslationWidth
    )
}

/// Completion gate for the UIKit leading-edge recognizer used by list roots.
/// Edge origin and horizontal intent are enforced by UIKit; this helper keeps
/// the distance/velocity policy deterministic and unit-testable.
func shouldTriggerLeadingEdgeSwipe(
    translationWidth: CGFloat,
    velocityWidth: CGFloat
) -> Bool {
    guard translationWidth > 0 else { return false }
    return translationWidth > AstridTokens.Gesture.swipeCommitDistance
        || velocityWidth > AstridTokens.Gesture.edgeCommitVelocity
}

/// The list view's swipe to open the sidebar, one rule for a list and a project (ADEV-931): on a
/// phone's list view (not its board, which has its own, and not the split layout, whose container
/// opens the drawer) a deliberate left-to-right swipe opens the sidebar.
///
/// In the split layout the swipe is the list's too once the iPad shell has something to reveal
/// (`splitRevealAvailable`, ADEV-967): the shell's own drag sat outside the list, and the list's
/// scrolling took the touch first, so the swipe worked on a phone and only now and then on an iPad.
func shouldListSwipeOpenSidebar(
    isSplitLayout: Bool,
    splitRevealAvailable: Bool = false,
    isBoardMode: Bool,
    translationWidth: CGFloat,
    translationHeight: CGFloat,
    predictedEndTranslationWidth: CGFloat
) -> Bool {
    // The sidebar is owned by the parent; a list view only sees the swipe while it is closed.
    let gate = MobileListSwipeGateState(isMobile: !isSplitLayout || splitRevealAvailable, mobileView: "list",
                                        showMobileSidebar: false, isBoardMode: isBoardMode)
    guard shouldHandleMobileListSwipe(gate) else { return false }
    return isRightwardSwipeGesture(
        translationWidth: translationWidth,
        translationHeight: translationHeight,
        predictedEndTranslationWidth: predictedEndTranslationWidth
    )
}

/// Whether the list view's UIKit leading-edge recognizer is installed (ADEV-931): the same gate.
func listLeadingEdgeSwipeIsEnabled(isSplitLayout: Bool, splitRevealAvailable: Bool = false,
                                   isBoardMode: Bool) -> Bool {
    (!isSplitLayout || splitRevealAvailable) && !isBoardMode
}

/// On a board the column carousel owns horizontal pans, EXCEPT at the left-most
/// column: there's nothing further left to scroll to, so a left-to-right swipe
/// should open the sidebar — matching a regular list.
func shouldBoardSwipeOpenSidebar(_ state: BoardSidebarSwipeState) -> Bool {
    guard state.isMobile, state.isAtLeftmostColumn else { return false }
    return isRightwardSwipeGesture(
        translationWidth: state.translationWidth,
        translationHeight: state.translationHeight,
        predictedEndTranslationWidth: state.predictedEndTranslationWidth
    )
}
