#if os(iOS)
import SwiftUI

/// A list view's swipe to open the sidebar, the list's counterpart of `boardSidebarSwipe`: a
/// left-to-right swipe anywhere on the list, plus the UIKit leading-edge recognizer that still
/// fires over rows. A list and a project both use it (ADEV-931: a project's list view had none).
/// A nil action is inert.
private struct ListSidebarSwipe: ViewModifier {
    let isBoardMode: Bool
    let onOpenSidebar: (() -> Void)?

    @Environment(\.usesSplitLayout) private var usesSplitLayout
    @Environment(\.splitSidebarReveal) private var splitSidebarReveal

    /// On a phone the list's own action; in the split layout the shell's (ADEV-967).
    private var action: (() -> Void)? {
        sidebarSwipeAction(isSplitLayout: usesSplitLayout, splitReveal: splitSidebarReveal,
                           onOpenSidebar: onOpenSidebar)
    }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        if shouldListSwipeOpenSidebar(
                            isSplitLayout: usesSplitLayout,
                            splitRevealAvailable: splitSidebarReveal != nil,
                            isBoardMode: isBoardMode,
                            translationWidth: value.translation.width,
                            translationHeight: value.translation.height,
                            predictedEndTranslationWidth: value.predictedEndTranslation.width
                        ) {
                            action?()
                        }
                    }
            )
            .leadingEdgeSwipe(
                isEnabled: action != nil
                    && listLeadingEdgeSwipeIsEnabled(isSplitLayout: usesSplitLayout,
                                                     splitRevealAvailable: splitSidebarReveal != nil,
                                                     isBoardMode: isBoardMode)
            ) {
                action?()
            }
    }
}

/// The lists pane's own pan. UIKit's rather than a simultaneous `DragGesture`, because the pane's
/// rows are buttons as wide as the pane: the finger lifts on the row it started on, so a
/// `DragGesture` hid the pane AND opened that list. This one takes the touch once it is a leftward
/// swipe, and refuses to begin for anything else, so taps and scrolling are left alone.
private struct SidebarPaneHidePan: UIGestureRecognizerRepresentable {
    let hide: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return -velocity.x > abs(velocity.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let translation = pan.translation(in: pan.view)
        // Where the fling would coast to, by UIKit's own deceleration (points per millisecond).
        let rate = UIScrollView.DecelerationRate.normal.rawValue
        let coast = pan.velocity(in: pan.view).x / 1000 * rate / (1 - rate)
        if shouldSwipeHideSidebarPane(translationWidth: translation.x, translationHeight: translation.y,
                                      predictedEndTranslationWidth: translation.x + coast) {
            hide()
        }
    }
}

/// The messages pane's swipe away (ADEV-1183). A wide table or decision grid inside a message
/// scrolls instead, as in the task panel.
private struct MessagesPaneHideSwipe: ViewModifier {
    let hide: () -> Void
    @State private var sidewaysScrollRegions: [CGRect] = []

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(SidewaysScrollRegions.self) { sidewaysScrollRegions = $0 }
            .simultaneousGesture(
                DragGesture(minimumDistance: SidebarDrawer.openSwipeMinDistance, coordinateSpace: .global)
                    .onEnded { value in
                        if shouldSwipeCloseTrailingPane(
                            start: value.startLocation,
                            sidewaysScrollRegions: sidewaysScrollRegions,
                            translationWidth: value.translation.width,
                            translationHeight: value.translation.height,
                            predictedEndTranslationWidth: value.predictedEndTranslation.width
                        ) {
                            hide()
                        }
                    }
            )
    }
}

extension View {
    /// Hides the iPad's messages pane on a left-to-right swipe that starts on it, toward the edge it
    /// slides out by (ADEV-1183). It used to reveal the lists, which the list beside it still does.
    func hidesMessagesPaneOnSwipe(_ hide: @escaping () -> Void) -> some View {
        modifier(MessagesPaneHideSwipe(hide: hide))
    }

    /// The iPad's profile page: a left-to-right swipe runs `action`, what the shell can reveal;
    /// nil is inert (ADEV-1145).
    func revealsSidebarOnSwipe(_ action: (() -> Void)?) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: SidebarDrawer.openSwipeMinDistance)
                .onEnded { value in
                    if isRightwardSwipeGesture(
                        translationWidth: value.translation.width,
                        translationHeight: value.translation.height,
                        predictedEndTranslationWidth: value.predictedEndTranslation.width
                    ) {
                        action?()
                    }
                }
        )
    }

    /// Hides the iPad's 3-column lists pane on a right-to-left swipe that starts on it (ADEV-1145).
    func hidesSidebarPaneOnSwipe(_ hide: @escaping () -> Void) -> some View {
        gesture(SidebarPaneHidePan(hide: hide))
    }

    /// Opens the sidebar on a left-to-right swipe over a phone's list view (ADEV-931).
    func listSidebarSwipe(isBoardMode: Bool, onOpenSidebar: (() -> Void)?) -> some View {
        modifier(ListSidebarSwipe(isBoardMode: isBoardMode, onOpenSidebar: onOpenSidebar))
    }
}
#endif
