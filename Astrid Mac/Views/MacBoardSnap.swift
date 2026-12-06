//  MacBoardSnap.swift
//  Astrid for Mac — the board's sideways snap (ADEV-551, ADEV-585).
//
//  On macOS 15 and later the board scrolls freely and, once the scroll is idle, settles on the
//  stop `BoardSnapRule` picks: a column's leading edge or either end of the board. On macOS 14,
//  which has no scroll phases, it keeps SwiftUI's view-aligned snap (`BoardScrollSnapModifier`).

#if os(macOS)
import SwiftUI

struct MacBoardSnapModifier: ViewModifier {
    /// The distance from one column's leading edge to the next's.
    let stride: CGFloat
    let columnCount: Int

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.modifier(MacBoardSettle(stride: stride, columnCount: columnCount))
        } else {
            content.modifier(BoardScrollSnapModifier(MacBoardView.scrollSnap))
        }
    }
}

/// The board's sideways scroll range, in `ScrollGeometry.contentOffset` coordinates (ADEV-585).
///
/// Two measurements disagree once the board has content margins: `contentSize` already counts
/// them, and `ScrollPosition.scrollTo(x:)` measures from the leading margin, not from
/// `contentOffset`'s origin. Taken at face value, each put a snap 20pt off its stop, so the board
/// never came to rest on one.
nonisolated struct BoardScrollSpan: Equatable, Sendable {
    var offset: CGFloat = 0
    var min: CGFloat = 0
    var max: CGFloat = 0

    init(offset: CGFloat = 0, min: CGFloat = 0, max: CGFloat = 0) {
        self.offset = offset
        self.min = min
        self.max = max
    }

    /// From the scroll geometry: `contentWidth` includes the content margins.
    init(contentOffset: CGFloat, contentWidth: CGFloat, containerWidth: CGFloat, leadingInset: CGFloat) {
        offset = contentOffset
        min = -leadingInset
        max = Swift.max(min, contentWidth - containerWidth - leadingInset)
    }

    /// The argument to `ScrollPosition.scrollTo(x:)` that brings the board to `target`.
    func scrollX(for target: CGFloat) -> CGFloat { target - min }
}

/// Follows one sideways gesture through its scroll phases and says where it should settle
/// (ADEV-551, ADEV-585).
///
/// A swipe that starts just after a snap can report a brief `.idle` before the board has moved.
/// Settling on that blip sent the board back to the column it was on, fighting the swipe, and the
/// swipe itself then went unsnapped. So an idle that has not moved past the dead zone is not the
/// end of the gesture.
@available(macOS 15, *)
nonisolated struct BoardSnapGesture: Sendable {
    /// Where the current gesture began; nil between gestures.
    private(set) var start: CGFloat?

    /// The offset to settle on, or nil to leave the board where it is.
    mutating func phaseChanged(from old: ScrollPhase, to new: ScrollPhase, span: BoardScrollSpan,
                               stride: CGFloat, columnCount: Int, deadZone: CGFloat = 4) -> CGFloat? {
        switch new {
        case .interacting, .decelerating:
            // A blip keeps the start it already has; momentum with no start of its own begins here.
            if start == nil { start = span.offset }
            return nil
        case .animating:
            // The board's own settle, or a column scrolled into view for a moved card.
            start = nil
            return nil
        case .idle:
            guard let begun = start, abs(span.offset - begun) >= deadZone else { return nil }
            start = nil
            let stops = BoardSnapRule.stops(minOffset: span.min, maxOffset: span.max,
                                            stride: stride, columnCount: columnCount)
            let target = BoardSnapRule.target(start: begun, end: span.offset, stops: stops, deadZone: deadZone)
            return abs(target - span.offset) > 0.5 ? target : nil
        default:
            return nil
        }
    }
}

@available(macOS 15, *)
private struct MacBoardSettle: ViewModifier {
    let stride: CGFloat
    let columnCount: Int

    @State private var position = ScrollPosition()
    @State private var span = BoardScrollSpan()
    @State private var gesture = BoardSnapGesture()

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
            .onScrollPhaseChange { old, new in
                guard let target = gesture.phaseChanged(from: old, to: new, span: span,
                                                        stride: stride, columnCount: columnCount)
                else { return }
                withAnimation(MacMotion.medium) { position.scrollTo(x: span.scrollX(for: target)) }
            }
    }
}
#endif
