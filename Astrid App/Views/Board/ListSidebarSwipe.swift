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

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        if shouldListSwipeOpenSidebar(
                            isSplitLayout: usesSplitLayout,
                            isBoardMode: isBoardMode,
                            translationWidth: value.translation.width,
                            translationHeight: value.translation.height,
                            predictedEndTranslationWidth: value.predictedEndTranslation.width
                        ) {
                            onOpenSidebar?()
                        }
                    }
            )
            .leadingEdgeSwipe(
                isEnabled: onOpenSidebar != nil
                    && listLeadingEdgeSwipeIsEnabled(isSplitLayout: usesSplitLayout, isBoardMode: isBoardMode)
            ) {
                onOpenSidebar?()
            }
    }
}

extension View {
    /// Opens the sidebar on a left-to-right swipe over a phone's list view (ADEV-931).
    func listSidebarSwipe(isBoardMode: Bool, onOpenSidebar: (() -> Void)?) -> some View {
        modifier(ListSidebarSwipe(isBoardMode: isBoardMode, onOpenSidebar: onOpenSidebar))
    }
}
#endif
