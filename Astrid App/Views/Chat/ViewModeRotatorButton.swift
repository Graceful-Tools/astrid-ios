import SwiftUI

/// The header's view-mode dropdown (ADEV-901): List, Board, Messages, each with its icon, and the
/// header button shows the view you are in. It used to be a button rotating through the three,
/// its icon naming the NEXT view, so it never said where you were.
///
/// Which views it offers is `viewModeOptions` (HeaderViewToggle.swift): Board only where the list
/// has a board, Messages only where they replace the list rather than sit beside it as a pane.
/// With only one view to offer the caller hides it, as it hid the rotator.
struct ViewModeRotatorButton: View {
    @ThemedPalette private var palette
    @Binding var mode: HeaderToggleSegment
    let hasBoard: Bool
    /// False where list messages are a pane beside the list instead of a view that replaces it
    /// (iPad 2- and 3-column) — choosing them there would hide the list to show what is already up.
    var includesMessages: Bool = true

    var body: some View {
        Menu {
            Picker(selection: Binding(
                get: { mode },
                set: { picked in
                    withAnimation(.easeInOut(duration: AstridTokens.Motion.mediumDuration)) { mode = picked }
                })) {
                ForEach(viewModeOptions(hasBoard: hasBoard, includesMessages: includesMessages),
                        id: \.self) { option in
                    Label(NSLocalizedString(option.titleKey, comment: ""), systemImage: option.symbolName)
                        .tag(option)
                }
            } label: {
                Text(NSLocalizedString("view_mode.title", comment: ""))
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: mode.symbolName)
                Text(NSLocalizedString(mode.titleKey, comment: ""))
                Image(systemName: "chevron.down")
                    .font(Theme.Typography.caption2())
            }
            .font(Theme.Typography.headline())
            .foregroundColor(palette.textPrimary)
        }
        .accessibilityLabel(Text(NSLocalizedString("view_mode.title", comment: "")))
        .accessibilityValue(Text(NSLocalizedString(mode.titleKey, comment: "")))
        .accessibilityIdentifier("taskList.viewModeRotator")
    }
}
