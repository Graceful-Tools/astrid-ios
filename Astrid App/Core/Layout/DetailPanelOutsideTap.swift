//  DetailPanelOutsideTap.swift
//  A tap or click outside the task detail panel closes it — iPad (ADEV-860) and the Mac's pop-out
//  (ADEV-829) read the same rule.
//
//  The rule, kept pure so it can be asserted:
//  - a TAP — down and up within a few points — so a scroll, or a card drag that starts beside the
//    panel, never closes it;
//  - landing outside the panel (both ends);
//  - and the tap did not change the selection itself: a tap on another row or card opens that
//    task, and a tap on the open row already toggles it closed.
//
//  The iPad watcher below only counts touches in the window's own view tree. Sheets, popovers and
//  menus opened from inside the detail are presented above that tree (or in their own window, like
//  the keyboard), so a tap in them never closes the panel.

import CoreGraphics
import Foundation

enum DetailPanelOutsideTap {

    /// How far a pointer may travel between down and up and still be a click (Mac).
    static let pointerSlop: CGFloat = 4
    /// How far a finger may travel and still be a tap (iPad). A finger lands less exactly than a
    /// pointer; UIKit's own tap recogniser gives up at about the same distance.
    static let touchSlop: CGFloat = 10

    /// Whether a press from `down` to `up` is a tap outside `panel`. All three in one space.
    static func isOutsideTap(down: CGPoint, up: CGPoint, panel: CGRect?, slop: CGFloat) -> Bool {
        guard let panel, panel.width > 0, panel.height > 0 else { return false }
        guard hypot(up.x - down.x, up.y - down.y) <= slop else { return false }
        return !panel.contains(down) && !panel.contains(up)
    }

    /// Whether that tap should close the panel, given the open task before it and after the tap
    /// was handled (iPad: one task at a time).
    static func closes(before: String?, after: String?) -> Bool {
        before != nil && before == after
    }

    /// The Mac's selection is a set; its pop-out shows exactly one task.
    static func closes(before: Set<String>, after: Set<String>) -> Bool {
        before.count == 1 && before == after
    }

    /// Full screen covers everything, so there is no outside to tap.
    static func isActive(hasOpenTask: Bool, isFullScreen: Bool) -> Bool {
        hasOpenTask && !isFullScreen
    }
}

#if os(iOS)
import SwiftUI
import UIKit

/// Watches the window for taps outside the open panel. A class, so the recogniser's callbacks read
/// live values rather than the ones captured when it was installed.
@MainActor
final class DetailPanelOutsideTapWatcher: NSObject, UIGestureRecognizerDelegate {
    var isActive = false
    /// The panel's card, in window (global) coordinates.
    var panel: CGRect?
    var openTaskId: () -> String? = { nil }
    var close: () -> Void = {}

    /// Long enough for the row or card the tap landed on to have changed the selection first.
    private static let settleDelay: TimeInterval = 0.08

    private weak var window: UIWindow?
    private var recognizer: UITapGestureRecognizer?
    private var down: (point: CGPoint, taskId: String?)?

    func attach(to window: UIWindow?) {
        guard let window, window !== self.window else { return }
        detach()
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        self.window = window
        recognizer = tap
    }

    func detach() {
        if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
        recognizer = nil
        window = nil
        down = nil
    }

    // Never competes with the list, the board or the detail's own controls.
    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated { record(touch) }
        return true
    }

    private func record(_ touch: UITouch) {
        // A sheet or popover presented over the panel sits beside the root view's tree, not in it.
        guard isActive, let window, let root = window.rootViewController?.view,
              touch.view?.isDescendant(of: root) == true else {
            down = nil
            return
        }
        down = (touch.location(in: window), openTaskId())
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let press = down, let window else { return }
        down = nil
        let up = recognizer.location(in: window)
        guard DetailPanelOutsideTap.isOutsideTap(down: press.point, up: up, panel: panel,
                                                 slop: DetailPanelOutsideTap.touchSlop) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            guard let self, self.isActive,
                  DetailPanelOutsideTap.closes(before: press.taskId, after: self.openTaskId())
            else { return }
            self.close()
        }
    }
}

/// A zero-size view whose only job is to find the window to watch.
private struct DetailPanelOutsideTapProbe: UIViewRepresentable {
    let watcher: DetailPanelOutsideTapWatcher

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.watcher = watcher
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.watcher = watcher
        watcher.attach(to: uiView.window)
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: ()) {
        uiView.watcher?.detach()
    }

    final class ProbeView: UIView {
        weak var watcher: DetailPanelOutsideTapWatcher?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { watcher?.detach() } else { watcher?.attach(to: window) }
        }
    }
}

struct DetailPanelOutsideTapModifier: ViewModifier {
    let isActive: Bool
    let panel: CGRect?
    /// The open task. Read through the binding when the tap settles, so the watcher sees what the
    /// row's own tap just did to it.
    @Binding var selection: Task?

    @State private var watcher = DetailPanelOutsideTapWatcher()

    func body(content: Content) -> some View {
        content
            .background(DetailPanelOutsideTapProbe(watcher: watcher).frame(width: 0, height: 0))
            .onChange(of: isActive, initial: true) { _, active in watcher.isActive = active }
            .onChange(of: panel, initial: true) { _, frame in watcher.panel = frame }
            .onAppear {
                let selection = $selection
                watcher.openTaskId = { selection.wrappedValue?.id }
                watcher.close = { selection.wrappedValue = nil }  // the container animates the slide-out
            }
    }
}

extension View {
    /// A tap outside the open task detail panel closes it (ADEV-860).
    func detailPanelClosesOnOutsideTap(isActive: Bool, panel: CGRect?,
                                       selection: Binding<Task?>) -> some View {
        modifier(DetailPanelOutsideTapModifier(isActive: isActive, panel: panel, selection: selection))
    }
}
#endif
