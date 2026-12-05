//  MacBoardSnap.swift
//  Astrid for Mac — the board's sideways snap (ADEV-551).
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

@available(macOS 15, *)
private struct MacBoardSettle: ViewModifier {
    let stride: CGFloat
    let columnCount: Int

    private struct Span: Equatable {
        var offset: CGFloat = 0
        var min: CGFloat = 0
        var max: CGFloat = 0
    }

    @State private var position = ScrollPosition()
    @State private var span = Span()
    /// Where the current gesture began; nil between gestures.
    @State private var gestureStart: CGFloat?

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Span.self) { geometry in
                Span(offset: geometry.contentOffset.x,
                     min: -geometry.contentInsets.leading,
                     max: max(-geometry.contentInsets.leading,
                              geometry.contentSize.width - geometry.containerSize.width
                                + geometry.contentInsets.trailing))
            } action: { _, new in
                span = new
            }
            .onScrollPhaseChange { old, new in
                if new == .interacting, old == .idle || old == .animating {
                    gestureStart = span.offset
                }
                guard new == .idle, let start = gestureStart else { return }
                gestureStart = nil
                let stops = BoardSnapRule.stops(minOffset: span.min, maxOffset: span.max,
                                                stride: stride, columnCount: columnCount)
                let target = BoardSnapRule.target(start: start, end: span.offset, stops: stops)
                guard abs(target - span.offset) > 0.5 else { return }
                withAnimation(MacMotion.medium) { position.scrollTo(x: target) }
            }
    }
}
#endif
