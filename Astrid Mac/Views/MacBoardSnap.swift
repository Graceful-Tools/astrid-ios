//  MacBoardSnap.swift
//  Astrid for Mac — the board's sideways paging (ADEV-315, ADEV-551, ADEV-585).
//
//  The board pages the way the web board does (astrid-web `lib/board-page-scroll.ts`, ADEV-287):
//  one horizontal wheel push or trackpad swipe slides one screenful of columns and stops on a
//  column edge. The rest of that gesture, inertia included, is swallowed until the wheel has been
//  quiet for 120ms. Vertical scrolling is untouched, so the card lists still scroll.
//
//  Jon, 2026-12-05: "the web is really great. I push right on the mouse wheel and I see the board
//  views on the right ... see the board view on web and reproduce on the mac app." Two earlier
//  attempts let the scroll run freely and snapped it afterwards from SwiftUI's scroll phases.
//  A mouse wheel has no phases, and the trackpad's phases blinked idle mid-gesture, so the board
//  sprang back. Paging on the wheel event itself, as the web does, avoids both.
//
//  macOS 14 has no `ScrollPosition`, so there it keeps SwiftUI's view-aligned snap.

#if os(macOS)
import AppKit
import SwiftUI

struct MacBoardSnapModifier: ViewModifier {
    /// The distance from one column's leading edge to the next's.
    let stride: CGFloat
    let columnCount: Int

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.modifier(MacBoardPager(stride: stride, columnCount: columnCount))
        } else {
            content.modifier(BoardScrollSnapModifier(MacBoardView.scrollSnap))
        }
    }
}

/// The board's sideways scroll range, in `ScrollGeometry.contentOffset` coordinates.
///
/// Two measurements disagree once the board has content margins: `contentSize` already counts
/// them, and `ScrollPosition.scrollTo(x:)` measures from the leading margin, not from
/// `contentOffset`'s origin. Taken at face value, each put the board 20pt off a column.
nonisolated struct BoardScrollSpan: Equatable, Sendable {
    var offset: CGFloat = 0
    var min: CGFloat = 0
    var max: CGFloat = 0
    var width: CGFloat = 0

    init(offset: CGFloat = 0, min: CGFloat = 0, max: CGFloat = 0, width: CGFloat = 0) {
        self.offset = offset
        self.min = min
        self.max = max
        self.width = width
    }

    /// From the scroll geometry: `contentWidth` includes the content margins.
    init(contentOffset: CGFloat, contentWidth: CGFloat, containerWidth: CGFloat, leadingInset: CGFloat) {
        offset = contentOffset
        min = -leadingInset
        max = Swift.max(min, contentWidth - containerWidth - leadingInset)
        width = containerWidth
    }

    /// The offset that puts each column's leading edge at the margin.
    func columnLefts(stride: CGFloat, count: Int) -> [CGFloat] {
        (0..<Swift.max(count, 0)).map { min + CGFloat($0) * stride }
    }

    /// The argument to `ScrollPosition.scrollTo(x:)` that brings the board to `target`.
    func scrollX(for target: CGFloat) -> CGFloat { target - min }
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
    mutating func handle(deltaX: CGFloat, deltaY: CGFloat, precise: Bool, at time: TimeInterval) -> Action {
        let dx = precise ? deltaX : deltaX * Self.pointsPerLine
        let dy = precise ? deltaY : deltaY * Self.pointsPerLine
        guard dx != 0, abs(dx) > abs(dy) else { return .pass }
        let quiet = time - lastEvent > Self.quietGap
        lastEvent = time
        if paging, !quiet { return .swallow }
        guard abs(dx) >= 4 else { return .swallow }
        paging = true
        return .page(dx < 0 ? 1 : -1)
    }
}

@available(macOS 15, *)
private struct MacBoardPager: ViewModifier {
    let stride: CGFloat
    let columnCount: Int

    @State private var position = ScrollPosition()
    @State private var span = BoardScrollSpan()
    @State private var pager = BoardWheelPager()
    /// Where the board is heading, so a push during the slide pages on from there.
    @State private var heading: CGFloat?

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: BoardScrollSpan.self) { geometry in
                BoardScrollSpan(contentOffset: geometry.contentOffset.x,
                                contentWidth: geometry.contentSize.width,
                                containerWidth: geometry.containerSize.width,
                                leadingInset: geometry.contentInsets.leading)
            } action: { _, new in
                span = new
            }
            .background(MacWheelCatcher { event in handle(event) })
    }

    /// True when the event was taken for paging and must not scroll the board itself.
    private func handle(_ event: NSEvent) -> Bool {
        switch pager.handle(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                            precise: event.hasPreciseScrollingDeltas, at: event.timestamp) {
        case .pass:
            return false
        case .swallow:
            return true
        case .page(let direction):
            let from = heading ?? span.offset
            let target = BoardPageRule.target(columnLefts: span.columnLefts(stride: stride, count: columnCount),
                                              offset: from, width: span.width, direction: direction,
                                              minOffset: span.min, maxOffset: span.max)
            guard abs(target - from) > 0.5 else { return true }
            heading = target
            withAnimation(MacMotion.medium, completionCriteria: .logicallyComplete) {
                position.scrollTo(x: span.scrollX(for: target))
            } completion: {
                if heading == target { heading = nil }
            }
            return true
        }
    }
}

/// Watches scroll-wheel events over the view it backs and offers each to `onWheel`; an event it
/// takes (returns true for) never reaches the scroll view.
private struct MacWheelCatcher: NSViewRepresentable {
    let onWheel: (NSEvent) -> Bool

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onWheel = onWheel
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.onWheel = onWheel }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) { view.stop() }

    final class CatcherView: NSView {
        var onWheel: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)),
                      self.onWheel?(event) == true
                else { return event }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#endif
