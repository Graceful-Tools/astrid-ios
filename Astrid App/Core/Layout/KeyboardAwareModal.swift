import Combine
import SwiftUI

/// A modal a person types in stands in the middle of the space they can see (ADEV-1446).
///
/// UIKit already moves an iPad form sheet to the middle of the room above a docked keyboard, when it
/// fits there. Two kinds did not move: a sheet taller than that room (every full form in landscape),
/// and a sheet with detents, which iPadOS pins to the bottom of the window. So on iPad a modal with a
/// text field is a form sheet with no detents, held to the room above the keyboard while it is up.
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
/// The content sets the height, and the sheet fits it. A sheet follows its content both ways;
/// a `PresentationSizing` with a changing height shrank a sheet and never grew it back, and the
/// sheet's `preferredContentSize` did nothing (both measured, iPadOS 27.2).
private struct KeyboardAwareModal: ViewModifier {
    let fitsContent: Bool
    @ObservedObject private var room = ModalKeyboardRoom.shared

    init(fitsContent: Bool) {
        self.fitsContent = fitsContent
        _ = KeyboardLayoutObserver.shared  // listening before the modal's field takes focus
    }

    func body(content: Content) -> some View {
        content
            // The height the sheet asks for; the content then fills the sheet, which is a little taller.
            .frame(idealHeight: fitsContent ? nil : iPadPaneLayout.formSheetHeight(limit: room.limit),
                   maxHeight: fitsContent ? nil : .infinity)
            // The modal is wholly above the keyboard, so its content makes no room for one.
            .ignoresSafeArea(room.limit == nil ? [] : .keyboard, edges: .bottom)
            .background(SheetKeyboardRegion(limit: room.limit))
            .presentationSizing(.form.fitted(horizontal: false, vertical: true))
    }
}

/// Stops the sheet's hosting controller making room for the keyboard. It added the part of the sheet
/// a floating keyboard covers to the content's height, so the sheet grew by it (New List, 680pt to
/// 878pt), and `ignoresSafeArea` inside the sheet does not reach it.
///
/// A sheet that fitted above the docked keyboard can stay at that place when the keyboard floats.
/// That is UIKit's own (it does so with no modifier here), and laying the sheet out again does not
/// move it.
private struct SheetKeyboardRegion: UIViewControllerRepresentable {
    /// `ModalKeyboardRoom.limit`; nil leaves the sheet to UIKit and SwiftUI.
    let limit: CGFloat?

    func makeUIViewController(context: Context) -> Finder { Finder() }

    func updateUIViewController(_ finder: Finder, context: Context) {
        finder.limit = limit
        finder.apply()
    }

    final class Finder: UIViewController {
        var limit: CGFloat?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        /// The sheet's controller is the outermost one this is inside.
        func apply() {
            var outermost: UIViewController = self
            while let parent = outermost.parent { outermost = parent }
            guard outermost.presentingViewController != nil,
                  let host = outermost as? UIHostingController<AnyView> else { return }
            host.safeAreaRegions = limit == nil ? .all : .container
        }    }
}

/// How tall a modal may be over the keyboard.
@MainActor
final class ModalKeyboardRoom: ObservableObject {
    static let shared = ModalKeyboardRoom()

    /// Nil until a keyboard has shown, and in a window with no room for a modal above one.
    @Published private(set) var limit: CGFloat?

    func keyboardMoves(limit newLimit: CGFloat?) {
        if limit != newLimit { limit = newLimit }
    }
}
#endif
