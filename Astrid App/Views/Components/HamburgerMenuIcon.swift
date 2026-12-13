import SwiftUI

/// Custom hamburger menu icon with 2 horizontal lines at 80% width
struct HamburgerMenuIcon: View {
    /// The glyph's square, matching a standard SF Symbol. `RowTextColumn` centres it.
    static let size: CGFloat = 24

    @ThemedPalette private var palette

    var body: some View {
        VStack(spacing: 5) {
            // Top line
            RoundedRectangle(cornerRadius: 1.5)
                .fill(palette.textPrimary)
                .frame(width: 19.2, height: 2) // 80% of 24pt (standard icon size)

            // Bottom line
            RoundedRectangle(cornerRadius: 1.5)
                .fill(palette.textPrimary)
                .frame(width: 19.2, height: 2)
        }
        .frame(width: Self.size, height: Self.size)
    }
}

/// The hamburger's tap area: a 120×60 target laid over a header's leading corner, wider than the
/// glyph, so the sidebar opens without aiming at 24 points. Every header that opens the sidebar
/// from a `HamburgerMenuIcon` uses this one (ADEV-872: a project's header drew a glyph-sized button).
/// A nil action adds nothing, as where the sidebar is a permanent pane.
private struct HamburgerTapTarget: ViewModifier {
    static let size = CGSize(width: 120, height: 60)
    /// Where the target sits, matching the floating header's outer padding.
    static let inset: CGFloat = 8

    let action: (() -> Void)?

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if let action {
                Button(action: action) {
                    Color.clear
                        .frame(width: Self.size.width, height: Self.size.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("navigation.lists", comment: ""))
                .accessibilityIdentifier("taskList.menu")
                .offset(x: Self.inset, y: Self.inset)
                .transaction { $0.animation = nil }  // Don't animate the target with the header
            }
        }
    }
}

extension View {
    /// Lays the shared hamburger tap area over this header (ADEV-872).
    func hamburgerTapTarget(_ action: (() -> Void)?) -> some View {
        modifier(HamburgerTapTarget(action: action))
    }
}

#Preview("Light Mode") {
    HamburgerMenuIcon()
        .padding()
        .background(Color.white)
}

#Preview("Dark Mode") {
    HamburgerMenuIcon()
        .padding()
        .background(Color.black)
        .preferredColorScheme(.dark)
}

#Preview("In Navigation Bar") {
    NavigationStack {
        Text("Content")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: {}) {
                        HamburgerMenuIcon()
                    }
                }
            }
    }
}
