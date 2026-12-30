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
    static let settleDelay: TimeInterval = AstridTokens.Motion.drawerSpringDuration

    /// The open swipe's and the close drag's minimum distances (core gesture tokens, ADEV-1025).
    static let openSwipeMinDistance = CGFloat(AstridTokens.Gesture.swipeMinDistance)
    static let closeDragMinDistance = CGFloat(AstridTokens.Gesture.drawerDragMinDistance)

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
        #if DEBUG
        SidebarMotionTrace.begin()
        #endif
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

/// The drawer's look, one source for the phone shell, the iPad drawer layouts and Settings
/// (ADEV-1025: each copied these numbers). `progress` runs 0 (closed) → 1 (open).
extension View {
    /// The content the drawer slides over: shadowed, dimmed and desaturated as it opens, and
    /// inert once nearly open.
    func sidebarDrawerContentLook(progress: CGFloat) -> some View {
        self
            .shadow(color: .black.opacity(AstridTokens.State.drawerContentShadowOpacity * progress),
                    radius: 10, x: -5, y: 0)
            .opacity(1.0 - (AstridTokens.State.drawerContentDim * progress))
            .saturation(1.0 - (AstridTokens.State.drawerContentDesaturate * progress))
            .allowsHitTesting(progress < AstridTokens.State.drawerContentInertProgress)
    }

    /// The sidebar underneath: rises, grows and fades in as the drawer opens.
    func sidebarDrawerRise(progress: CGFloat) -> some View {
        let scale = AstridTokens.State.drawerSidebarScale
        let rise = AstridTokens.State.drawerSidebarRise
        let opacity = AstridTokens.State.drawerSidebarOpacity
        return self
            .scaleEffect(scale + ((1 - scale) * progress))
            .offset(y: rise - (rise * progress))
            .opacity(opacity + ((1 - opacity) * progress))
            // Closed, it still sits under the content, and its rows answered VoiceOver's touch in place
            // of the words drawn over them (ADEV-1577).
            .accessibilityHidden(progress == 0)
    }
}
#endif
