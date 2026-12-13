//  FloatingHeaderChrome.swift
//  The header a list draws over its rows and board, shared with a project so the two read as one
//  view (ADEV-869: "Project board view should work exactly like list board view!"). The project had
//  its own flat title row and no full-screen button; both now come from here.

#if os(iOS)
import SwiftUI

/// The floating, rounded header bar: the theme's header surface, a soft shadow, inset to the rows'
/// margins.
struct FloatingHeaderChrome: ViewModifier {
    @AppStorage("themeMode") private var themeMode: String = "ocean"
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(background)
            .cornerRadius(Theme.radiusLarge)
            .shadow(color: Color.black.opacity(0.08), radius: 4, x: 0, y: 2)
            .padding(.horizontal, 8)  // Match task row horizontal margins
            .padding(.top, Theme.spacing8)
    }

    @ViewBuilder
    private var background: some View {
        let theme = ThemeMode.resolvedName(themeMode, colorScheme: colorScheme)
        if theme == "light" {
            // Light theme: thin material for the glass effect
            Rectangle().fill(Theme.LiquidGlass.secondaryGlassMaterial)
        } else if theme == "ocean" {
            Color.white  // Solid white header on Ocean theme
        } else {
            theme == "dark" ? Theme.Dark.headerBg : Theme.headerBg
        }
    }
}

extension View {
    /// The list's floating header bar (ADEV-869).
    func floatingHeaderChrome() -> some View { modifier(FloatingHeaderChrome()) }
}

/// Board full screen on iPad (a34d0163): drops the picker and the messages pane so the board fills
/// the window. One button for a list's board and a project's (ADEV-869). Shared with the pane
/// container through AppStorage, and it survives a relaunch, so a board you expanded stays expanded.
struct BoardFullScreenButton: View {
    @AppStorage("iPadBoardFullScreen") private var boardFullScreen: Bool = false
    @ThemedPalette private var palette

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: AstridTokens.Motion.mediumDuration)) { boardFullScreen.toggle() }
        } label: {
            Image(systemName: boardFullScreen
                  ? "arrow.down.right.and.arrow.up.left"
                  : "arrow.up.left.and.arrow.down.right")
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
                .accessibilityLabel(Text(NSLocalizedString(
                    boardFullScreen ? "board.exit_full_screen" : "board.full_screen",
                    comment: "")))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("board.fullScreen")
    }
}
#endif
