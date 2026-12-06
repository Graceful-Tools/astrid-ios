//  MacBoardSnap.swift
//  Astrid for Mac — the board's sideways paging (ADEV-315, ADEV-551, ADEV-585, ADEV-635).
//
//  The board pages the way the web board does (astrid-web `lib/board-page-scroll.ts`, ADEV-287):
//  one horizontal wheel push or trackpad swipe slides one screenful of columns and stops on a
//  column edge. The rest of that gesture, inertia included, is swallowed until the wheel has been
//  quiet for 120ms. Vertical scrolling is untouched, so the card lists still scroll. With no card
//  selected, ← and → page too; with one selected they move its due date, as on the web.
//
//  Jon, 2026-12-05: "the web is really great. I push right on the mouse wheel and I see the board
//  views on the right ... see the board view on web and reproduce on the mac app." Then, on the
//  build that paged through SwiftUI's `ScrollPosition`: "I try to swipe and it just doesn't do
//  anything. cannot scroll, cannot swipe, cannot use left, right arrows." That build swallowed
//  every sideways event and relied on `ScrollPosition.scrollTo(x:)` to move the board; where that
//  call does not take, nothing moves at all. It also measured a page as the whole scroll view,
//  most of a column of which sits under the sidebar.
//
//  So this drives the board's own `NSScrollView` (SwiftUI's horizontal ScrollView is one), the
//  same on every macOS the app supports. Its content insets say how much of it the sidebar
//  covers. An event is only taken when there is a scroll view to move.

#if os(macOS)
import AppKit
import SwiftUI

/// The board's sideways scroll range, in its clip view's coordinates: the clip's `bounds.minX`.
///
/// The scroll view runs under the sidebar, and its leading content inset is the sidebar plus the
/// board's gutter, so the first column rests at `-leadingInset`. Only the part between the insets
/// is a page: measuring the whole scroll view put most of a column under the sidebar.
nonisolated struct BoardScrollSpan: Equatable, Sendable {
    var offset: CGFloat = 0
    var min: CGFloat = 0
    var max: CGFloat = 0
    /// The width of the board that is actually in view, between the insets.
    var width: CGFloat = 0
    /// How far the clip origin is from the first column's resting place.
    var leadingInset: CGFloat = 0

    init(offset: CGFloat = 0, min: CGFloat = 0, max: CGFloat = 0, width: CGFloat = 0) {
        self.offset = offset
        self.min = min
        self.max = max
        self.width = width
        leadingInset = -min
    }

    /// From the `NSScrollView`: its clip view's bounds, its document's width, its content insets.
    init(clipOriginX: CGFloat, clipWidth: CGFloat, documentWidth: CGFloat,
         leadingInset: CGFloat, trailingInset: CGFloat) {
        offset = clipOriginX
        min = -leadingInset
        max = Swift.max(min, documentWidth + trailingInset - clipWidth)
        width = Swift.max(0, clipWidth - leadingInset - trailingInset)
        self.leadingInset = leadingInset
    }

    /// The offset that puts each column's leading edge at the gutter. `contentLeading` is where
    /// the columns start in the scroll view's document.
    func columnLefts(stride: CGFloat, count: Int, contentLeading: CGFloat = 0) -> [CGFloat] {
        (0..<Swift.max(count, 0)).map { contentLeading + CGFloat($0) * stride - leadingInset }
    }
}

/// One page from here, as the web computes it (`boardPageTarget`, astrid-web ADEV-287): the
/// column edge nearest one screen-width away, always moving at least one column, clamped to the
/// board's ends so the first and last columns are always reachable.
nonisolated enum BoardPageRule {
    static func target(columnLefts: [CGFloat], offset: CGFloat, width: CGFloat, direction: Int,
                       minOffset: CGFloat, maxOffset: CGFloat) -> CGFloat {
        let clamp = { (x: CGFloat) in Swift.max(minOffset, Swift.min(maxOffset, x)) }
        let goal = offset + CGFloat(direction) * width
        let snapped = columnLefts.min { abs($0 - goal) < abs($1 - goal) } ?? minOffset
        if direction > 0, snapped <= offset {
            return clamp(columnLefts.first { $0 > offset + 1 } ?? maxOffset)
        }
        if direction < 0, snapped >= offset {
            return clamp(columnLefts.last { $0 < offset - 1 } ?? minOffset)
        }
        return clamp(snapped)
    }
}

/// Turns the wheel stream into pages, as the web's `onWheel` does: one page per push or swipe.
nonisolated struct BoardWheelPager: Sendable {
    enum Action: Equatable, Sendable {
        /// Not a sideways scroll: let it through to the card lists.
        case pass
        /// Part of a push that has already paged, or too small to count.
        case swallow
        /// Page this way: 1 toward the columns on the right, -1 toward the left.
        case page(Int)
    }

    /// The gap that ends one push and lets the next one page.
    static let quietGap: TimeInterval = 0.12
    /// A mouse's line-based wheel reports lines; the web sees about this many points per line.
    static let pointsPerLine: CGFloat = 10

    private var lastEvent: TimeInterval = -.infinity
    private var paging = false

    /// `deltaX`/`deltaY` are AppKit's `scrollingDelta`s: a negative `deltaX` scrolls toward the
    /// columns on the right, the web's positive `deltaX`.
    /// The page this push asked for could not happen: let the rest of the push try again.
    mutating func cancel() { paging = false }

    /// `startsGesture` is a trackpad's began phase: fingers back down is a new push, even inside
    /// the last one's inertia.
    mutating func handle(deltaX: CGFloat, deltaY: CGFloat, precise: Bool, startsGesture: Bool = false,
                         at time: TimeInterval) -> Action {
        if startsGesture { paging = false }
        let dx = precise ? deltaX : deltaX * Self.pointsPerLine
        let dy = precise ? deltaY : deltaY * Self.pointsPerLine
        guard dx != 0, abs(dx) > abs(dy) else { return .pass }
        let quiet = time - lastEvent > Self.quietGap
        lastEvent = time
        // A quiet gap ends the last push, whatever this event's size. A mouse tilt opens with an
        // event too small to page; if that left `paging` set while refreshing the clock, the
        // ~100ms stream behind it was never quiet, so every push after the first was swallowed.
        if quiet { paging = false }
        if paging { return .swallow }
        guard abs(dx) >= 4 else { return .swallow }
        paging = true
        return .page(dx < 0 ? 1 : -1)
    }
}

/// Pages the board it sits in. Put it in the background of the board's columns, inside the
/// horizontal ScrollView, so it can reach that scroll view.
struct MacBoardPaging: NSViewRepresentable {
    /// The distance from one column's leading edge to the next's.
    let stride: CGFloat
    let columnCount: Int
    /// ← and → page the board only when no card is selected; with one they move its due date.
    let arrowsPage: Bool

    func makeNSView(context: Context) -> PagingView {
        let view = PagingView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: PagingView, context: Context) {
        view.stride = stride
        view.columnCount = columnCount
        view.arrowsPage = arrowsPage
    }

    static func dismantleNSView(_ view: PagingView, coordinator: ()) { view.stop() }

    final class PagingView: NSView {
        var stride: CGFloat = 0
        var columnCount = 0
        var arrowsPage = false

        private var monitor: Any?
        private var pager = BoardWheelPager()
        /// Where the board is heading, so a push during the slide pages on from there.
        private var heading: CGFloat?
        /// Every board on screen. A project shows one per list, and an arrow key pages only one.
        private static let boards = NSHashTable<PagingView>.weakObjects()

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            Self.boards.add(self)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
                guard let self, self.take(event) else { return event }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            Self.boards.remove(self)
        }

        /// True when the event paged this board (or belongs to a push that already did).
        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor,
                  let scrollView = enclosingScrollView else { return false }
            switch event.type {
            case .scrollWheel:
                guard Self.isPointer(at: event.locationInWindow, over: scrollView, in: window) else { return false }
                let starts = event.phase.contains(.began) || event.phase.contains(.mayBegin)
                switch pager.handle(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                                    precise: event.hasPreciseScrollingDeltas, startsGesture: starts,
                                    at: event.timestamp) {
                case .pass: return false
                case .swallow: return true
                case .page(let direction):
                    guard page(direction, in: scrollView) else {
                        // Never swallow a push that moved nothing: plain scrolling beats a frozen board.
                        pager.cancel()
                        return false
                    }
                    return true
                }
            case .keyDown:
                guard arrowsPage, let direction = BoardArrowKey.direction(keyCode: event.keyCode,
                                                                          modifiers: event.modifierFlags),
                      !(window.firstResponder is NSText), self === arrowBoard(in: window) else { return false }
                return page(direction, in: scrollView)
            default:
                return false
            }
        }

        /// Over the board itself, not the sidebar it runs under or a pop-out over it.
        private static func isPointer(at point: NSPoint, over scrollView: NSScrollView, in window: NSWindow) -> Bool {
            guard let root = window.contentView?.superview ?? window.contentView,
                  let hit = root.hitTest(point) else { return false }
            return hit.isDescendant(of: scrollView)
        }

        /// The board under the pointer, else the first on screen.
        private func arrowBoard(in window: NSWindow) -> PagingView? {
            let onScreen = Self.boards.allObjects.filter {
                $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.enclosingScrollView != nil
            }
            let pointer = window.mouseLocationOutsideOfEventStream
            return onScreen.first { board in
                board.enclosingScrollView.map { Self.isPointer(at: pointer, over: $0, in: window) } ?? false
            } ?? onScreen.first
        }

        /// Slides the board one page. False when it could not move although it is not at that end
        /// yet, so the caller lets the event scroll the board the ordinary way.
        private func page(_ direction: Int, in scrollView: NSScrollView) -> Bool {
            let clip = scrollView.contentView
            let span = BoardScrollSpan(clipOriginX: clip.bounds.minX, clipWidth: clip.bounds.width,
                                       documentWidth: scrollView.documentView?.frame.width ?? 0,
                                       leadingInset: scrollView.contentInsets.left,
                                       trailingInset: scrollView.contentInsets.right)
            let leading = scrollView.documentView.map { convert(bounds, to: $0).minX } ?? 0
            let from = heading ?? span.offset
            let target = BoardPageRule.target(
                columnLefts: span.columnLefts(stride: stride, count: columnCount, contentLeading: leading),
                offset: from, width: span.width, direction: direction, minOffset: span.min, maxOffset: span.max)
            guard abs(target - from) > 0.5 else {
                return direction > 0 ? from >= span.max - 0.5 : from <= span.min + 0.5
            }
            heading = target
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion ? 0 : MacMotion.mediumDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(NSPoint(x: target, y: clip.bounds.minY))
            } completionHandler: { [weak self] in
                scrollView.reflectScrolledClipView(clip)
                if self?.heading == target { self?.heading = nil }
            }
            return true
        }
    }
}

/// ← and → with no modifier (arrow keys always carry the function and keypad flags).
nonisolated enum BoardArrowKey {
    static func direction(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Int? {
        guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return nil }
        switch keyCode {
        case 123: return -1
        case 124: return 1
        default: return nil
        }
    }
}
#endif
