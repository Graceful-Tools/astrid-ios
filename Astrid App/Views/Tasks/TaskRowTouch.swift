//  TaskRowTouch.swift
//  A list row's two touches: a tap opens (or toggles) it, a long press selects it (ADEV-1327).
//
//  The press is a UIKit recognizer because SwiftUI's `onLongPressGesture` never fires on a row that
//  also drags (`TaskRowNestingDrop`): the drag's lift takes the touch. This one recognizes beside
//  the lift and the list's scrolling, and gives up as soon as the finger moves.

#if os(iOS)
import SwiftUI

struct TaskRowTouch: ViewModifier {
    let onTap: () -> Void
    /// nil where a row cannot be selected.
    let onLongPress: (() -> Void)?
    /// The press turned out to be picking the row up to drag it.
    let onDrag: () -> Void

    /// The finger is still down after a long press: lifting it is not a tap.
    @State private var isPressing = false

    func body(content: Content) -> some View {
        content
            .onTapGesture { if !isPressing { onTap() } }
            .gesture(RowLongPress(isEnabled: onLongPress != nil,
                                  began: { isPressing = true; onLongPress?() },
                                  dragged: onDrag,
                                  ended: { isPressing = false }))
    }
}

private struct RowLongPress: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let began: () -> Void
    let dragged: () -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = AstridTokens.Gesture.contextMenuPressMs / 1000
        press.cancelsTouchesInView = false
        press.delegate = context.coordinator
        press.isEnabled = isEnabled
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) {
        if press.isEnabled != isEnabled { press.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        switch press.state {
        case .began:
            context.coordinator.start = press.location(in: nil)
            began()
        case .changed:
            guard let start = context.coordinator.start else { return }
            let now = press.location(in: nil)
            if hypot(now.x - start.x, now.y - start.y) > press.allowableMovement { reportDrag(context) }
        case .ended, .cancelled, .failed:
            // The system takes the touch away when its drag starts.
            if press.state == .cancelled { reportDrag(context) }
            context.coordinator.start = nil
            // After the tap that the same lift would be has had its turn.
            DispatchQueue.main.async(execute: ended)
        default:
            break
        }
    }

    /// Once a press, whichever sign of a drag comes first.
    private func reportDrag(_ context: Context) {
        guard context.coordinator.start != nil else { return }
        context.coordinator.start = nil
        dragged()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Where the press began, until it ends or becomes a drag.
        var start: CGPoint?

        func gestureRecognizer(_ press: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif
