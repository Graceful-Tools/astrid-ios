import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Whether this window shows the split (iPad) layout — decided once, in `MainTabView`, by
/// `iPadPaneLayout.usesSplitLayout`, and read by the views below it that used to ask
/// `UIDevice.current.userInterfaceIdiom == .pad` themselves. An unfolded foldable iPhone reports
/// the phone idiom while showing the split layout, so the idiom is the wrong question (AITD-521).
///
/// Defaults to the idiom, for a view presented outside `MainTabView` (a sheet, a preview). The Mac
/// window always shows the details beside the list, so it is split there (ADEV-955: the shared row
/// compiles for the Mac too).
private struct UsesSplitLayoutKey: EnvironmentKey {
    #if os(iOS)
    static let defaultValue = UIDevice.current.userInterfaceIdiom == .pad
    #else
    static let defaultValue = true
    #endif
}

extension EnvironmentValues {
    var usesSplitLayout: Bool {
        get { self[UsesSplitLayoutKey.self] }
        set { self[UsesSplitLayoutKey.self] = newValue }
    }

    /// What the iPad shell does when the list or board below it is swiped left to right (ADEV-967):
    /// reveal the list picker, or close the open task. Nil when there is nothing to reveal, which
    /// leaves the list's swipe inert in the split layout.
    @Entry var splitSidebarReveal: (() -> Void)? = nil

    /// Shows the iPad's hidden messages pane (ADEV-1130). Nil while the pane is on screen, or where
    /// there is none; set, the header over the list draws the button that calls it.
    @Entry var showMessagesPane: (() -> Void)? = nil
}
