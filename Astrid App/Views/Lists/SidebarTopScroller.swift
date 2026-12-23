#if os(iOS)
import SwiftUI
import UIKit

/// Scrolls the side list to its real top edge (ADEV-1168).
///
/// `ScrollViewProxy.scrollTo("top")` stops at the first ROW, which leaves the section's margin above
/// it scrolled away: the next opening drew the logo 35 pt too high. So this asks the list's own
/// scroll view for the top. `ScrollPosition.scrollTo(edge: .top)` does nothing on a List (iOS 27.2).
@MainActor
final class SidebarTopScroller {
    /// Held here rather than looked up from the row, which is gone once the list scrolls past it.
    fileprivate weak var list: UIScrollView?

    func scrollToTop() {
        guard let list else { return }
        let top = CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top)
        list.setContentOffset(top, animated: true)
    }
}

/// Goes behind a row of the list, and finds the scroll view that row sits in.
struct SidebarTopScrollerProbe: UIViewRepresentable {
    let scroller: SidebarTopScroller

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.scroller = scroller
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.scroller = scroller
        uiView.findList()
    }

    final class ProbeView: UIView {
        weak var scroller: SidebarTopScroller?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            findList()
        }

        func findList() {
            guard window != nil else { return }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            if let list = view as? UIScrollView { scroller?.list = list }
        }
    }
}
#endif
