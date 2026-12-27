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

    /// The finger is still down after a long press: lifting it is not a tap.
    @State private var isPressing = false

    func body(content: Content) -> some View {
        content
            .onTapGesture { if !isPressing { onTap() } }
            .gesture(RowLongPress(isEnabled: onLongPress != nil,
                                  began: { isPressing = true; onLongPress?() },
                                  ended: { isPressing = false }))
    }
}

private struct RowLongPress: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let began: () -> Void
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
            began()
        case .ended, .cancelled, .failed:
            // After the tap that the same lift would be has had its turn.
            DispatchQueue.main.async(execute: ended)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ press: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif
