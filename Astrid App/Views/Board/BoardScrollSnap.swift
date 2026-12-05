import SwiftUI

/// How a board's sideways scroll settles, on iPad and on the Mac (ADEV-315).
///
/// `.byColumn` is `.viewAligned(limitBehavior: .alwaysByOne)`: ONE swipe moves ONE column and the
/// board settles on that column's leading edge. Plain `.viewAligned` snaps to whichever column
/// edge the fling happens to land nearest, so on a multi-column board a normal-length swipe often
/// does not travel far enough to reach the next edge and springs back to where it started — which
/// reads as the board ignoring you until you swipe several times.
///
/// `.page`: a single column fills the container, so a page and a column are the same distance and
/// paging already moves exactly one.
nonisolated enum BoardScrollSnap: Equatable, Sendable {
    case byColumn
    case page

    init(multiColumn: Bool) {
        self = multiColumn ? .byColumn : .page
    }
}

/// Where the Mac board settles once a sideways scroll comes to rest (ADEV-551).
///
/// Jon, 2026-12-05: "cannot scroll back to view waiting board on mac. scroll left/right doesn't
/// work reliably. should snap". SwiftUI's `.viewAligned(.alwaysByOne)` on a Mac trackpad moved one
/// column per gesture at most, sprang back from short flings, and treated only column edges as
/// stops, though the board's far end is usually not one. So the Mac board scrolls freely and,
/// when the scroll is idle, settles on the nearest stop in the direction it travelled. The stops
/// are each column's leading edge, plus both ends of the board, so the first column (Waiting) and
/// the last (Done) are always reachable.
nonisolated enum BoardSnapRule {
    /// The offsets the board may rest at, ascending, all within `minOffset...maxOffset`.
    static func stops(minOffset: CGFloat, maxOffset: CGFloat, stride: CGFloat, columnCount: Int) -> [CGFloat] {
        guard stride > 0, maxOffset > minOffset else { return [minOffset] }
        var stops = (0..<max(columnCount, 1)).map { minOffset + CGFloat($0) * stride }.filter { $0 < maxOffset }
        stops.append(maxOffset)
        return stops
    }

    /// Where to settle: a gesture that barely moved (under `deadZone`) returns to the nearest stop;
    /// otherwise the first stop at or past where it came to rest, in the direction it moved.
    static func target(start: CGFloat, end: CGFloat, stops: [CGFloat], deadZone: CGFloat = 4) -> CGFloat {
        guard let first = stops.first, let last = stops.last else { return end }
        let moved = end - start
        if abs(moved) < deadZone {
            return stops.min { abs($0 - end) < abs($1 - end) } ?? end
        }
        if moved > 0 {
            return stops.first { $0 >= end - 0.5 } ?? last
        }
        return stops.last { $0 <= end + 0.5 } ?? first
    }
}

/// SwiftUI's `.paging` and `.viewAligned` scroll-target behaviors are different opaque types, so
/// they can't be switched with a ternary. Apply to the horizontal `ScrollView` whose content
/// carries `.scrollTargetLayout()`.
struct BoardScrollSnapModifier: ViewModifier {
    let snap: BoardScrollSnap

    init(_ snap: BoardScrollSnap) { self.snap = snap }
    init(multiColumn: Bool) { self.snap = BoardScrollSnap(multiColumn: multiColumn) }

    func body(content: Content) -> some View {
        switch snap {
        case .byColumn:
            if #available(iOS 18.0, macOS 15.0, *) {
                content.scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            } else {
                // macOS 14 (the Mac's floor) has no `.alwaysByOne`: snap to the nearest column edge.
                content.scrollTargetBehavior(.viewAligned)
            }
        case .page: content.scrollTargetBehavior(.paging)
        }
    }
}
