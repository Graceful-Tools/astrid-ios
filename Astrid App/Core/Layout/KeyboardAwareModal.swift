import SwiftUI

/// A modal a person types in stands in the middle of the space they can see (ADEV-1446).
///
/// UIKit already moves an iPad form sheet to the middle of the room above a docked keyboard, when it
/// fits there. Two kinds did not move: a sheet taller than that room (every full form in landscape),
/// and a sheet with detents, which iPadOS pins to the bottom of the window. So on iPad a modal with a
/// text field is a form sheet with no detents, held to the room above the keyboard while it is up.
/// The keyboard gone or floating, it has its usual size and place again.
extension View {
    /// Put this on the content of every sheet with a text field in it.
    ///
    /// - Parameters:
    ///   - detents: The sheet's detents on iPhone. An iPad has none; leave empty for a full sheet.
    ///   - fitsContent: On iPad, as tall as its content. For a short prompt with no scrolling page.
    @ViewBuilder
    func keyboardAwareModal(detents: Set<PresentationDetent> = [], fitsContent: Bool = false) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            modifier(KeyboardAwareModal(fitsContent: fitsContent))
        } else if detents.isEmpty {
            self
        } else {
            presentationDetents(detents)
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct KeyboardAwareModal: ViewModifier {
    let fitsContent: Bool
    @ObservedObject private var keyboard = KeyboardLayoutObserver.shared

    func body(content: Content) -> some View {
        content
            // The modal clears the keyboard itself. SwiftUI's own room for it, kept after the keyboard
            // floated (ADEV-963), made a modal sized to its content taller than its content.
            .ignoresSafeArea(.keyboard, edges: keyboard.modalHeightLimit == nil ? [] : .bottom)
            .presentationSizing(KeyboardAwareSizing(limit: keyboard.modalHeightLimit, fitsContent: fitsContent))
            .onChange(of: keyboard.modalHeightLimit) {
                // After this pass, so UIKit reads the size SwiftUI has just set.
                DispatchQueue.main.async { KeyboardLayoutObserver.placeModalAgain() }
            }
    }
}

/// A form sheet, no taller than `limit`.
private struct KeyboardAwareSizing: PresentationSizing {
    let limit: CGFloat?
    let fitsContent: Bool

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        let form = FormPresentationSizing.form
        var size = fitsContent
            ? form.fitted(horizontal: false, vertical: true).proposedSize(for: root, context: context)
            : form.proposedSize(for: root, context: context)
        if let limit { size.height = min(size.height ?? limit, limit) }
        return size
    }
}
#endif
