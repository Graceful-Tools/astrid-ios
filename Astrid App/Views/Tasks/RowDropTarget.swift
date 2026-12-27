//  RowDropTarget.swift
//  A drop target that works inside a `List` row on iOS (ADEV-1342).
//
//  SwiftUI's `.onDrop` on a row is never called there: the list's own collection view answers for
//  the drag first and refuses it (traced on iOS 27.2, neither the row nor the list heard a thing).
//  UIKit asks the deepest view that can take a drop, so this one is a real view inside the row.

#if os(iOS)
import SwiftUI
import UIKit

struct RowDropTarget: UIViewRepresentable {
    /// Lit while the drag is over this target.
    let isTargeted: Binding<Bool>
    /// The drag is over, wherever it was let go. Every target the drag met hears it.
    let onDragEnded: () -> Void
    /// The dragged text, once it has been let go here.
    let onDrop: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = DropOnlyView()
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.target = self }

    /// Seen by drags alone: a tap, a press or a scroll goes to the row underneath.
    private final class DropOnlyView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            event?.type == .touches ? nil : super.hitTest(point, with: event)
        }
    }

    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var target: RowDropTarget

        init(_ target: RowDropTarget) { self.target = target }

        /// Rows from this list only: text dragged in from another app names no task.
        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            session.localDragSession != nil && session.canLoadObjects(ofClass: NSString.self)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
            target.isTargeted.wrappedValue = true
        }

        func dropInteraction(_ interaction: UIDropInteraction,
                             sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            UIDropProposal(operation: .move)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
            target.isTargeted.wrappedValue = false
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
            target.isTargeted.wrappedValue = false
            target.onDragEnded()
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            let onDrop = target.onDrop
            _ = session.loadObjects(ofClass: NSString.self) { items in
                if let text = items.first as? String { onDrop(text) }
            }
        }
    }
}
#endif
