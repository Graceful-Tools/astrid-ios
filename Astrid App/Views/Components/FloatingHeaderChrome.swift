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
    /// The list's floating header bar (ADEV-869). Applied only by `SurfaceHeader` (ADEV-955).
    func floatingHeaderChrome() -> some View { modifier(FloatingHeaderChrome()) }
}

/// The one header over a list, search and a project (ADEV-955). They were three — the search one
/// with its own shadow, background and a literal inset — and a fix to one had to be copied to the
/// others. The hamburger sits over the rows' checkboxes and the title starts where task titles
/// start (ADEV-454); the actions sit at the trailing edge, spaced as one group. `check:contracts`
/// (`one-surface-header`) keeps the chrome and the tap area here.
struct SurfaceHeader<Title: View, Actions: View>: View {
    /// Draw the hamburger glyph. Off where the sidebar is a permanent pane.
    let showsMenu: Bool
    /// Opens the sidebar from the header's leading corner; nil adds no tap area.
    let onMenuTap: (() -> Void)?
    private let title: Title
    private let actions: Actions
    /// The iPad's hidden messages pane, shown from here (ADEV-1130).
    @Environment(\.showMessagesPane) private var showMessagesPane

    init(showsMenu: Bool = true, onMenuTap: (() -> Void)?,
         @ViewBuilder title: () -> Title, @ViewBuilder actions: () -> Actions) {
        self.showsMenu = showsMenu
        self.onMenuTap = onMenuTap
        self.title = title()
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: .zero) {
            if showsMenu {
                let menuPadding = RowTextColumn.centeringInLeadingColumn(width: HamburgerMenuIcon.size)
                // The glyph only; the tap area over the header's corner is `hamburgerTapTarget` (ADEV-872).
                HamburgerMenuIcon()
                    .padding(.leading, menuPadding.leading)
                    .padding(.trailing, menuPadding.trailing)
            }
            title
                .padding(.leading, showsMenu ? .zero : Theme.spacing16)
            Spacer(minLength: .zero)
            // Core's comfortable header gap (ADEV-997), iOS's 16.
            HStack(spacing: AstridTokens.Layout.Comfortable.headerControlGap) {
                actions
                // Last, right of the gear: beside where the pane it opens will be.
                if let showMessagesPane {
                    MessagesPaneButton(isHidden: true, action: showMessagesPane)
                }
            }
        }
        .padding(.trailing, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
        .floatingHeaderChrome()
        .hamburgerTapTarget(onMenuTap)
    }
}

extension SurfaceHeader where Actions == EmptyView {
    /// A header with no actions, as search's.
    init(showsMenu: Bool = true, onMenuTap: (() -> Void)?, @ViewBuilder title: () -> Title) {
        self.init(showsMenu: showsMenu, onMenuTap: onMenuTap, title: title, actions: { EmptyView() })
    }
}

extension View {
    /// A row of controls on the same line as a `SurfaceHeader`'s beside it: the header's insets and
    /// the height its hamburger gives it (ADEV-1130).
    func surfaceHeaderRow() -> some View {
        frame(height: HamburgerMenuIcon.size)
            .padding(.vertical, Theme.spacing12)
            .padding(.horizontal, Theme.spacing16)
            .padding(.top, Theme.spacing8)
    }
}

/// The iPad's messages button (ADEV-1130): in the list's header while the pane is hidden, at the
/// pane's leading edge while it shows. Drawn like the header's other controls.
struct MessagesPaneButton: View {
    let isHidden: Bool
    let action: () -> Void
    @ThemedPalette private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: MessagesPaneIcon.systemName)
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(NSLocalizedString(isHidden ? "chat.show_messages" : "chat.hide_messages",
                                                   comment: "")))
        .accessibilityIdentifier("messages.togglePane")
    }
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
