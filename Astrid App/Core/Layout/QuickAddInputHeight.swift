import Combine
import CoreGraphics
import Foundation

/// How tall the quick-add task input is allowed to grow.
///
/// It used to be a hardcoded 200pt, so a long title stopped growing at roughly
/// eight lines and started scrolling inside itself while most of the screen sat
/// empty. The ceiling should be the room that actually exists.

/// The tallest the quick-add text input may become: everything between the top
/// safe area and the top of the keyboard, less the bar's own chrome.
///
/// `keyboardTopY` is the keyboard's top edge in screen coordinates, which is
/// the screen height when no keyboard is up — so a dismissal widens the ceiling
/// with no special case. Keyboard notifications can report an off-screen frame
/// mid-animation, hence the floor: the field must stay usable at one line
/// whatever geometry arrives.
func quickAddMaxInputHeight(keyboardTopY: CGFloat,
                            topSafeAreaInset: CGFloat,
                            barChromeHeight: CGFloat,
                            minHeight: CGFloat) -> CGFloat {
    let available = keyboardTopY - topSafeAreaInset - barChromeHeight
    guard available.isFinite else { return minHeight }
    return max(minHeight, available)
}

#if canImport(UIKit)
import UIKit

/// Publishes the top edge of the keyboard in screen coordinates, plus the top
/// safe-area inset — the two live inputs `quickAddMaxInputHeight` needs.
///
/// A shared singleton: every board column renders its own quick-add footer, and
/// one observer for the app is cheaper than one per column.
///
/// iOS only. The shared `Core/` tree compiles into the Mac target too, and the
/// Mac quick-add has no software keyboard to avoid.
@MainActor
final class KeyboardLayoutObserver: ObservableObject {
    static let shared = KeyboardLayoutObserver()

    /// Screen-space y of the keyboard's top edge. Defaults to the screen height
    /// (no keyboard), which is also what it returns to on dismissal.
    @Published private(set) var keyboardTopY: CGFloat
    @Published private(set) var topSafeAreaInset: CGFloat
    /// The iPad's floating keyboard is up (ADEV-963). It covers a corner and takes no room, so
    /// the app ignores the keyboard safe area while it shows (`ignoresFloatingKeyboard()`).
    @Published private(set) var isFloating = false
    /// The room an iPad window keeps at its bottom for the keyboard (ADEV-963,
    /// `iPadPaneLayout.keyboardBottomRoom`). On iPad the panes ignore SwiftUI's keyboard safe
    /// area, which kept a docked keyboard's room after the keyboard floated, and the window root
    /// pads by this instead (`keepsKeyboardRoom()`).
    @Published private(set) var bottomRoom: CGFloat = 0
    /// The tallest an iPad modal may be over the keyboard as it is now (ADEV-1446,
    /// `keyboardAwareModal`). Nil until a keyboard has shown, and in a window with no room.
    @Published private(set) var modalHeightLimit: CGFloat?

    /// Have UIKit place the modal on screen again. Resized by SwiftUI as the keyboard moved, a form
    /// sheet kept its place above a docked keyboard after it floated (ADEV-1446, iPadOS 27.2).
    static func placeModalAgain() {
        var top = activeScene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let sheet = top?.sheetPresentationController else { return }
        sheet.animateChanges { sheet.invalidateDetents() }
        sheet.containerView?.setNeedsLayout()
    }

    private var observers: [NSObjectProtocol] = []

    private init() {
        keyboardTopY = KeyboardLayoutObserver.currentScreenHeight
        topSafeAreaInset = KeyboardLayoutObserver.currentTopSafeAreaInset

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?
                .cgRectValue
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
            MainActor.assumeIsolated {
                self?.apply(keyboardFrame: frame, duration: duration)
            }
        })
        observers.append(center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?
                .cgRectValue
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
            MainActor.assumeIsolated {
                // Floating the keyboard posts a "will hide" that carries the floating frame
                // (iPadOS 27.2, ADEV-963); reading it as gone switched the floating state off.
                let screen = KeyboardLayoutObserver.currentScreenBounds
                self?.apply(keyboardFrame: iPadPaneLayout.keyboardFrameAfterHide(frame, screen: screen),
                            duration: duration)
            }
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// The key window's own bottom inset (the home indicator); UIKit's window inset never
    /// includes the keyboard. The floor of `bottomRoom`, read live before any keyboard shows.
    static var windowBottomInset: CGFloat {
        activeScene?.keyWindow?.safeAreaInsets.bottom ?? 0
    }

    private static var activeScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static var currentScreenBounds: CGRect {
        activeScene?.screen.bounds ?? UIScreen.main.bounds
    }

    private static var currentScreenHeight: CGFloat { currentScreenBounds.height }

    private static var currentTopSafeAreaInset: CGFloat {
        activeScene?.keyWindow?.safeAreaInsets.top ?? 0
    }

    /// A nil frame means "no keyboard". A frame parked off the bottom of the
    /// screen — a dismissal, or the floating iPad keyboard mid-move — means the
    /// same thing, so it is clamped to the screen height rather than special-cased.
    private func apply(keyboardFrame: CGRect?, duration: Double?) {
        topSafeAreaInset = KeyboardLayoutObserver.currentTopSafeAreaInset
        let screen = KeyboardLayoutObserver.currentScreenBounds
        let screenHeight = screen.height
        setBottomRoom(for: keyboardFrame, screen: screen, duration: duration)
        guard let keyboardFrame else {
            setFloating(false)
            keyboardTopY = screenHeight
            return
        }
        // A floating keyboard leaves the whole height free (ADEV-963).
        let floating = iPadPaneLayout.keyboardIsFloating(frame: keyboardFrame, screen: screen)
        setFloating(floating)
        keyboardTopY = floating ? screenHeight : min(keyboardFrame.minY, screenHeight)
    }

    /// Published only on a change: every view that ignores the floating keyboard reads it.
    private func setFloating(_ value: Bool) {
        if isFloating != value { isFloating = value }
    }

    /// The keyboard frame arrives in screen coordinates; the room is measured in the window, which
    /// is smaller than the screen in Split View and Stage Manager. Moves with the keyboard.
    private func setBottomRoom(for keyboardFrame: CGRect?, screen: CGRect, duration: Double?) {
        let window = KeyboardLayoutObserver.activeScene?.keyWindow
        let inWindow = keyboardFrame.map { frame in
            window.map { $0.convert(frame, from: $0.screen.coordinateSpace) } ?? frame
        }
        let bounds = window?.bounds ?? screen
        let bottomInset = window?.safeAreaInsets.bottom ?? 0
        let room = iPadPaneLayout.keyboardBottomRoom(
            keyboardFrame: inWindow, window: bounds, screen: screen, windowBottomInset: bottomInset)
        let limit = iPadPaneLayout.modalHeightAboveKeyboard(
            windowHeight: bounds.height, topInset: topSafeAreaInset, keyboardRoom: room)
        if limit != modalHeightLimit { modalHeightLimit = limit }
        guard room != bottomRoom else { return }
        withAnimation(.easeOut(duration: duration ?? 0)) { bottomRoom = room }
    }
}

import SwiftUI

/// The iPad's floating keyboard covers part of the window and takes no room, as it does in
/// Apple's apps. SwiftUI still reported a docked keyboard's safe area for it on iPadOS 27, so
/// every pane shrank and redrew while it showed, and again as it moved (ADEV-963, Jon's
/// screenshot 2026-12-19). Switching the ignore on only while it floated was not enough: once the
/// keyboard had been docked, SwiftUI kept its room after it floated (second pass, measured on the
/// 11" simulator, iPadOS 27.2). So on iPad SwiftUI's keyboard safe area is always ignored, and the
/// window root keeps the room the app measures itself (`KeyboardLayoutObserver.bottomRoom`).
/// iPhone keeps SwiftUI's own avoidance.
private struct IgnoresFloatingKeyboard: ViewModifier {
    let keepsRoom: Bool
    @ObservedObject private var keyboard = KeyboardLayoutObserver.shared
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func body(content: Content) -> some View {
        // The whole bottom safe area, not only the keyboard's: SwiftUI's stale keyboard state also
        // swallowed the home indicator's inset, and the add-task bar fell to the screen's edge.
        // Padding inside the ignore: outside it, the ignore swallowed the padding too.
        content
            .safeAreaPadding(.bottom, isPad && keepsRoom
                             ? max(KeyboardLayoutObserver.windowBottomInset, keyboard.bottomRoom) : 0)
            // Pinned to the top: a scrolling view that reaches the bottom counts the keyboard's room
            // in its smallest height, so in landscape a page and that room are taller than the
            // window. Centred, that pushed the header, search's field in it, off the top (ADEV-1441).
            // Outside the padding, which is part of the overflow.
            .frame(minHeight: isPad && keepsRoom ? .zero : nil,
                   maxHeight: isPad && keepsRoom ? .infinity : nil, alignment: .top)
            // The window root keeps its container inset: it pads nothing back.
            .ignoresSafeArea(isPad ? (keepsRoom ? .all : .keyboard) : [], edges: .bottom)
    }
}

extension View {
    /// Make room for the iPad's keyboard by the app's measure, not SwiftUI's (ADEV-963): only a
    /// docked keyboard takes room. Apply inside every `NavigationStack` (its root and each pushed
    /// destination), once per stack: a stack's screens are their own hosting controllers, which
    /// avoid the keyboard by themselves, and neither an ignore nor a padding outside the stack
    /// reaches them (measured: a root padding left the add-task bar under the docked keyboard).
    func ignoresFloatingKeyboard() -> some View {
        modifier(IgnoresFloatingKeyboard(keepsRoom: true))
    }

    /// The window root's ignore: it pads nothing, since its content is the stacks, which each
    /// keep the keyboard's room themselves (`ignoresFloatingKeyboard()`). Apply once per window.
    func ignoresKeyboardAtWindowRoot() -> some View {
        modifier(IgnoresFloatingKeyboard(keepsRoom: false))
    }
}
#endif
