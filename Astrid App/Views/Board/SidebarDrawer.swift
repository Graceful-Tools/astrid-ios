#if os(iOS)
import SwiftUI
import UIKit

/// The sidebar drawer's open and close, on the phone and in the iPad's drawer layouts. Every
/// screen goes through here, so the keyboard dismissal, the spring and the haptic that lands as
/// the drawer settles change together (ADEV-931: a project's sidebar opened without the haptic a
/// list's gives, because each screen hand-copied this).
@MainActor
enum SidebarDrawer {
    typealias Work = @MainActor @Sendable () -> Void

    /// How long the drawer spring takes to settle; the haptic waits for it.
    static let settleDelay: TimeInterval = 0.25

    /// The side effects, injectable so the order can be tested.
    struct Effects {
        var dismissKeyboard: Work
        var haptic: Work
        var after: @MainActor (TimeInterval, @escaping Work) -> Void

        static var live: Effects {
            Effects(
                dismissKeyboard: {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                },
                haptic: { UIImpactFeedbackGenerator(style: .light).impactOccurred() },
                after: { delay, work in
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { work() }
                }
            )
        }
    }

    /// Dismiss the keyboard (a drawer sliding out from under one looks broken), open with the
    /// drawer spring, and tap once it has settled.
    static func open(_ setOpen: () -> Void) {
        open(animation: ReducedMotion.drawerSpring(), effects: .live, setOpen)
    }

    static func open(animation: Animation?, effects: Effects, _ setOpen: () -> Void) {
        effects.dismissKeyboard()
        withAnimation(animation) { setOpen() }
        effects.after(settleDelay, effects.haptic)
    }

    /// Close with the drawer spring; once it has settled, run `onSettled` and tap.
    static func close(onSettled: @escaping Work = {}, _ setClosed: () -> Void) {
        close(animation: ReducedMotion.drawerSpring(), effects: .live, onSettled: onSettled, setClosed)
    }

    static func close(animation: Animation?, effects: Effects,
                      onSettled: @escaping Work = {}, _ setClosed: () -> Void) {
        withAnimation(animation) { setClosed() }
        let haptic = effects.haptic
        effects.after(settleDelay) {
            onSettled()
            haptic()
        }
    }
}
#endif
