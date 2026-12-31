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
    @State private var origin = BoardSwipeOrigin()
    /// Goes back to false when the system cancels a swipe too, which `onEnded` never hears of.
    @GestureState private var swiping = false

    func body(content: Content) -> some View {
        let action = sidebarSwipeAction(isSplitLayout: usesSplitLayout, splitReveal: splitSidebarReveal,
                                        onOpenSidebar: onOpenSidebar)
        content.simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .updating($swiping) { _, swiping, _ in swiping = true }
                .onChanged { origin.note(start: $0.startLocation, atFirstColumn: atFirstColumn) }
                .onEnded { value in
                    origin.note(start: value.startLocation, atFirstColumn: atFirstColumn)
                    let beganAtFirstColumn = origin.atFirstColumn
                    origin = BoardSwipeOrigin()
                    let decision = BoardSidebarSwipeState(
                        isMobile: action != nil,
                        isAtLeftmostColumn: beganAtFirstColumn,
                        translationWidth: value.translation.width,
                        translationHeight: value.translation.height,
                        predictedEndTranslationWidth: value.predictedEndTranslation.width
                    )
                    if shouldBoardSwipeOpenSidebar(decision) {
                        action?()
                    }
                }
        )
        // A cancelled swipe left its start behind, so the next one from the same spot was taken for
        // it and did not open the sidebar (ADEV-1577).
        .onChange(of: swiping) { _, swiping in
            if !swiping { origin = BoardSwipeOrigin() }
        }
    }
}

extension View {
    /// Opens the sidebar on a left-to-right swipe at the board's first column (ADEV-872).
    func boardSidebarSwipe(atFirstColumn: Bool, onOpenSidebar: (() -> Void)?) -> some View {
        modifier(BoardSidebarSwipe(atFirstColumn: atFirstColumn, onOpenSidebar: onOpenSidebar))
    }
}

/// Whether a swipe BEGAN at the board's first column (ADEV-1183). The board scrolls under the
/// finger, so a swipe that turns it back to the first column could already be there when it ends:
/// asked then, it opened the sidebar as well. Told apart by where they start, because a swipe the
/// system cancels never ends.
struct BoardSwipeOrigin: Equatable {
    private var start: CGPoint?
    private(set) var atFirstColumn = false

    /// Called on every move; only a swipe's first call counts.
    mutating func note(start: CGPoint, atFirstColumn: Bool) {
        guard start != self.start else { return }
        self.start = start
        self.atFirstColumn = atFirstColumn
    }
}

/// Whether the board shows its first column: `visible` is the scroll position's column, nil
/// before the board has settled anywhere (nothing is to its left then either).
func boardIsAtFirstColumn(visible: String?, firstColumnId: String?) -> Bool {
    visible == nil || visible == firstColumnId
}
