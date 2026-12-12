//  MacPopoutOutsideClick.swift
//  Astrid for Mac — a click outside the task detail pop-out closes it (ADEV-829).
//
//  The pop-out closed on ✕, Escape, a scroll or a list switch. A click on the board's empty space
//  or a list's blank area left it open, which is not how a pop-over behaves anywhere else on the
//  Mac or on web.
//
//  The rule, kept pure so it can be asserted:
//  - a CLICK — down and up within a few points — so a card drag that starts beside the pop-out
//    never closes it;
//  - landing outside the card (both ends);
//  - and the click did not change the selection itself: a click on another row or card opens
//    that task, and a click on the open card already toggles it closed.
//
//  Popovers, menus and sheets opened from inside the detail are their own windows, so a click in
//  them never reaches the monitor, which only watches the window the content area is in.

#if os(macOS)
import AppKit
import SwiftUI

/// The Mac's names for the rule the iPad panel shares (`DetailPanelOutsideTap`, ADEV-860).
enum MacPopoutOutsideClick {

    /// How far the pointer may travel between down and up and still be a click, not a drag.
    static let clickSlop: CGFloat = DetailPanelOutsideTap.pointerSlop

    /// Whether a press from `down` to `up` is a click outside `card`. All three in one space.
    static func isOutsideClick(down: CGPoint, up: CGPoint, card: CGRect?) -> Bool {
        DetailPanelOutsideTap.isOutsideTap(down: down, up: up, panel: card, slop: clickSlop)
    }

    /// Whether that click should close the pop-out, given the selection before it and after the
    /// click was handled. A pop-out shows exactly one task.
    static func closes(before: Set<String>, after: Set<String>) -> Bool {
        DetailPanelOutsideTap.closes(before: before, after: after)
    }
}

/// The pop-out's card reports its frame (global), so the monitor knows what "outside" is.
struct MacPopoutCardFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = value ?? nextValue()
    }
}

/// Applied to the view the pop-out overlays: closes it on a click elsewhere in that view.
struct MacPopoutOutsideClickModifier: ViewModifier {
    /// The pop-out style is on screen (never full screen, which has no "outside").
    let isActive: Bool
    @Binding var selection: Set<String>

    @State private var watcher = MacPopoutClickWatcher()
    @State private var cardFrame: CGRect?
    @State private var areaFrame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(MacPopoutCardFrameKey.self) { cardFrame = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { areaFrame = $0 }
            .background(MacPopoutClickProbe(watcher: watcher))
            .onChange(of: isActive, initial: true) { _, active in watcher.isActive = active }
            .onChange(of: cardFrame, initial: true) { _, frame in sync(frame, areaFrame) }
            .onChange(of: areaFrame) { _, area in sync(cardFrame, area) }
            .onAppear {
                watcher.selection = $selection
                watcher.start()
            }
            .onDisappear { watcher.stop() }
    }

    /// The card in the probe's own (flipped) space, which is where the clicks are measured.
    private func sync(_ card: CGRect?, _ area: CGRect) {
        watcher.card = card?.offsetBy(dx: -area.minX, dy: -area.minY)
    }
}

/// Owns the event monitor. A class, so the monitor's closure reads live values rather than the
/// ones captured when it was installed.
@MainActor
final class MacPopoutClickWatcher {
    var isActive = false
    var card: CGRect?
    var selection: Binding<Set<String>>?
    weak var probe: NSView?

    private var monitor: Any?
    private var down: (point: CGPoint, selection: Set<String>)?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        down = nil
    }

    private func handle(_ event: NSEvent) {
        guard let probe, let window = probe.window, event.window === window, let selection else { return }
        let point = probe.convert(event.locationInWindow, from: nil)
        switch event.type {
        case .leftMouseDown:
            // Modified clicks belong to multi-select and the context menu.
            let plain = event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty
            down = (isActive && plain && probe.bounds.contains(point)) ? (point, selection.wrappedValue) : nil
        case .leftMouseUp:
            guard let press = down else { return }
            down = nil
            guard MacPopoutOutsideClick.isOutsideClick(down: press.point, up: point, card: card) else { return }
            // After the click is handled: a row or card it landed on has changed the selection by then.
            DispatchQueue.main.async { [weak self] in
                guard let self, let selection = self.selection, self.isActive,
                      MacPopoutOutsideClick.closes(before: press.selection, after: selection.wrappedValue)
                else { return }
                selection.wrappedValue.removeAll()
            }
        default:
            break
        }
    }
}

/// Puts an NSView behind the content area, so clicks can be measured in its space and filtered
/// to its window.
private struct MacPopoutClickProbe: NSViewRepresentable {
    let watcher: MacPopoutClickWatcher

    func makeNSView(context: Context) -> NSView {
        let view = FlippedView()
        view.watcher = watcher
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        watcher.probe = nsView
    }

    private final class FlippedView: NSView {
        weak var watcher: MacPopoutClickWatcher?
        override var isFlipped: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watcher?.probe = self
        }
        // Never takes a click: it only measures them.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// A click outside the task detail pop-out closes it (ADEV-829).
    func macPopoutClosesOnOutsideClick(isActive: Bool, selection: Binding<Set<String>>) -> some View {
        modifier(MacPopoutOutsideClickModifier(isActive: isActive, selection: selection))
    }
}
#endif
