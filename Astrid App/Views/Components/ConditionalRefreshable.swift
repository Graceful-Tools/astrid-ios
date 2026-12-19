import SwiftUI

/// Applies `.refreshable` only when there is an action — `.refreshable`
/// returns an opaque type, so it can't be toggled with a plain ternary.
/// Which scroll view gets one is `PullToRefreshHost`'s call (AITD-670):
/// the page on a list, each column's card scroll on a board.
///
/// Its own file so the Mac target compiles it with the board column (ADEV-955).
struct ConditionalRefreshable: ViewModifier {
    let action: (() async -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.refreshable { await action() }
        } else {
            content
        }
    }
}
