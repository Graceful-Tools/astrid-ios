import SwiftUI

/// The header's view switch, on iPhone and iPad alike.
///
/// Which views it offers is `viewModeOptions` (HeaderViewToggle.swift): Board only where the list
/// has a board, Messages only where they replace the list rather than sit beside it as a pane.
/// How it draws them is `viewModeSwitchPresentation` (ADEV-1024): one view draws nothing; two
/// draw a plain button wearing the icon of the view a tap switches TO (on the list, Messages; on
/// Messages, the list); three keep the dropdown (ADEV-901) — List, Board, Messages, each with its
/// icon — whose header button shows the icon of the view you are in, and only the icon.
struct ViewModeRotatorButton: View {
    @ThemedPalette private var palette
    @Binding var mode: HeaderToggleSegment
    let hasBoard: Bool
    /// False where list messages are a pane beside the list instead of a view that replaces it
    /// (iPad 2- and 3-column) — choosing them there would hide the list to show what is already up.
    var includesMessages: Bool = true

    private var options: [HeaderToggleSegment] {
        viewModeOptions(hasBoard: hasBoard, includesMessages: includesMessages)
    }

    private func choose(_ picked: HeaderToggleSegment) {
        withAnimation(.easeInOut(duration: AstridTokens.Motion.mediumDuration)) { mode = picked }
    }

    var body: some View {
        switch viewModeSwitchPresentation(options: options, current: mode) {
        case .hidden:
            EmptyView()
        case .toggle(let other):
            Button { choose(other) } label: { icons([other.symbolName]) }
                .buttonStyle(.plain)
                // Says where the tap goes; the view you are in is still the value.
                .accessibilityLabel(Text(NSLocalizedString(other.titleKey, comment: "")))
                .accessibilityValue(Text(NSLocalizedString(mode.titleKey, comment: "")))
                .accessibilityIdentifier("taskList.viewModeRotator")
        case .menu(let options):
            Menu {
                Picker(selection: Binding(get: { mode }, set: { choose($0) })) {
                    ForEach(options, id: \.self) { option in
                        Label(NSLocalizedString(option.titleKey, comment: ""), systemImage: option.symbolName)
                            .tag(option)
                    }
                } label: {
                    Text(NSLocalizedString("view_mode.title", comment: ""))
                }
                .pickerStyle(.inline)
            } label: {
                // Icon only (Jon, 2026-12-14): the name stays in the dropdown and the a11y value.
                icons(mode.headerLabelSymbols)
            }
            .accessibilityLabel(Text(NSLocalizedString("view_mode.title", comment: "")))
            .accessibilityValue(Text(NSLocalizedString(mode.titleKey, comment: "")))
            .accessibilityIdentifier("taskList.viewModeRotator")
        }
    }

    private func icons(_ symbols: [String]) -> some View {
        ForEach(symbols, id: \.self) { symbol in
            Image(systemName: symbol)
        }
        .font(Theme.Typography.headline())
        .foregroundColor(palette.textPrimary)
    }
}
