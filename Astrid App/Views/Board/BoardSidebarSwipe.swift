import SwiftUI

/// A board's own swipe to open the sidebar: at the first column a left-to-right swipe can't scroll
/// any further, so it opens the sidebar, while the board keeps every other sideways pan. The board's
/// horizontal scroll takes the pan before the container's swipe sees it, so a paged board needs
/// this itself. A list's board and a project's board both use it (ADEV-872: a project's board had
/// none). A nil action is inert: on an iPad whose lists pane is showing there is nothing to open.
private struct BoardSidebarSwipe: ViewModifier {
    let atFirstColumn: Bool
    let onOpenSidebar: (() -> Void)?

    @Environment(\.usesSplitLayout) private var usesSplitLayout
    @Environment(\.splitSidebarReveal) private var splitSidebarReveal

    func body(content: Content) -> some View {
        let action = sidebarSwipeAction(isSplitLayout: usesSplitLayout, splitReveal: splitSidebarReveal,
                                        onOpenSidebar: onOpenSidebar)
        content.simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    let decision = BoardSidebarSwipeState(
                        isMobile: action != nil,
                        isAtLeftmostColumn: atFirstColumn,
                        translationWidth: value.translation.width,
                        translationHeight: value.translation.height,
                        predictedEndTranslationWidth: value.predictedEndTranslation.width
                    )
                    if shouldBoardSwipeOpenSidebar(decision) {
                        action?()
                    }
                }
        )
    }
}

extension View {
    /// Opens the sidebar on a left-to-right swipe at the board's first column (ADEV-872).
    func boardSidebarSwipe(atFirstColumn: Bool, onOpenSidebar: (() -> Void)?) -> some View {
        modifier(BoardSidebarSwipe(atFirstColumn: atFirstColumn, onOpenSidebar: onOpenSidebar))
    }
}

/// Whether the board shows its first column: `visible` is the scroll position's column, nil
/// before the board has settled anywhere (nothing is to its left then either).
func boardIsAtFirstColumn(visible: String?, firstColumnId: String?) -> Bool {
    visible == nil || visible == firstColumnId
}
