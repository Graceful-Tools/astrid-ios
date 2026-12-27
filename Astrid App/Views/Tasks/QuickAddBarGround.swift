//  QuickAddBarGround.swift
//  The ground and outer chrome of the bar at the foot of a list: quick add, and the selection bar
//  that stands in its place while tasks are selected (ADEV-1327). One look, so the bar does not
//  jump when they swap.

#if os(iOS)
import SwiftUI

struct QuickAddBarGround: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean

    var body: some View {
        switch themeMode.resolved(for: colorScheme) {
        case .light:
            // Light theme: Use thin material for glass effect
            Rectangle().fill(Theme.LiquidGlass.secondaryGlassMaterial)
        case .dark:
            // The header-bar tier, so the floating card matches the task-list header.
            Theme.Dark.headerBg
        default:
            Color.white.opacity(0.8)  // 20% transparent white (ocean)
        }
    }
}

/// Outer chrome for the bar.
///
/// Default (list view): a floating rounded card with a lift shadow and
/// an 8pt side margin.
///
/// Board footer: flush — no corner radius, no shadow, no side margin —
/// so the bar spans the full column width and sits flat against the
/// column's bottom edge. The column's own `.clipShape` rounds the
/// bottom corners.
struct QuickAddOuterChrome: ViewModifier {
    let boardFooterStyle: Bool
    func body(content: Content) -> some View {
        if boardFooterStyle {
            content
        } else {
            content
                .cornerRadius(Theme.radiusLarge)
                .shadow(color: Color.black.opacity(0.1), radius: 8, x: 0, y: -2)
                .padding(.horizontal, 8)  // Match task row horizontal margins
                .padding(.bottom, 0)      // Sit at bottom, SwiftUI handles keyboard avoidance
        }
    }
}
#endif
