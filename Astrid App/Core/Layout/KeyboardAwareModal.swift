import Combine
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
    @ObservedObject private var room = ModalKeyboardRoom.shared

    init(fitsContent: Bool) {
        self.fitsContent = fitsContent
        _ = KeyboardLayoutObserver.shared  // listening before the modal's field takes focus
    }

    func body(content: Content) -> some View {
        content
            .presentationSizing(KeyboardAwareSizing(limit: room.limit, settled: room.settled, fitsContent: fitsContent))
            .onChange(of: room.settled) {
                // After this pass, so UIKit reads the size SwiftUI has just set.
                DispatchQueue.main.async { ModalKeyboardRoom.placeModalAgain() }
            }
    }
}

/// How tall a modal may be over the keyboard, and when to place it again.
///
/// Measured on iPadOS 27.2: a modal shrinks well while the keyboard rises, but one resized while the
/// keyboard floats or goes away kept the size and place it had above the docked one. So a smaller
/// limit counts at once, and a larger one when the keyboard has stopped.
@MainActor
final class ModalKeyboardRoom: ObservableObject {
    static let shared = ModalKeyboardRoom()

    /// Nil until a keyboard has shown, and in a window with no room for a modal above one.
    @Published private(set) var limit: CGFloat?
    /// Counts the times the keyboard stopped moving.
    @Published private(set) var settled = 0
    private var settling: DispatchWorkItem?

    func keyboardMoves(limit newLimit: CGFloat?, duration: Double?) {
        if let newLimit, newLimit < limit ?? .infinity { limit = newLimit }
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.limit = newLimit
                self?.settled += 1
            }
        }
        settling = work
        let wait = max(duration ?? 0, UINavigationController.hideShowBarDuration)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Have UIKit place the modal on screen again.
    static func placeModalAgain() {
        var top = KeyboardLayoutObserver.activeScene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let sheet = top?.sheetPresentationController else { return }
        sheet.animateChanges { sheet.invalidateDetents() }
        sheet.containerView?.setNeedsLayout()
    }
}

/// A form sheet, no taller than `limit`.
private struct KeyboardAwareSizing: PresentationSizing {
    let limit: CGFloat?
    /// Only here so SwiftUI asks for the size again once the keyboard has stopped.
    let settled: Int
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
