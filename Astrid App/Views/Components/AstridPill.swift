//  AstridPill.swift
//  The one pill (ADEV-166), on iOS and the Mac: tinted text in a capsule with a 15% wash of the
//  tint and a 40% hairline of it. The board-status pill on a list row and the completed-on pill on
//  a Done card both draw through this, so the capsule is stated once. When core's pill tokens land,
//  the numbers below read from `AstridTokens`.

import SwiftUI

struct AstridPill: View {
    /// Jon, 2026-11-20: a pill's wash is iOS's 15%.
    static let fillOpacity: Double = 0.15
    static let strokeOpacity: Double = 0.4
    static let strokeWidth: CGFloat = 1

    /// The font comes from the caller (`.font` on iOS, `.macFont` on Mac), so the pill matches the
    /// metadata beside it.
    let text: String
    let style: Style

    /// How the capsule is painted. `.tinted` is the usual pill; `.solid` is for the one thing on a
    /// card that has to stand out (the "New question" badge, ADEV-550).
    enum Style: Equatable {
        case tinted(Color)
        case solid(fill: Color, text: Color)
    }

    init(text: String, tint: Color) {
        self.init(text: text, style: .tinted(tint))
    }

    init(text: String, style: Style) {
        self.text = text
        self.style = style
    }

    var body: some View {
        switch style {
        case .tinted(let tint):
            label(tint)
                .background(Capsule().fill(tint.opacity(Self.fillOpacity)))
                .overlay(Capsule().stroke(tint.opacity(Self.strokeOpacity), lineWidth: Self.strokeWidth))
        case .solid(let fill, let ink):
            label(ink)
                .background(Capsule().fill(fill))
        }
    }

    private func label(_ ink: Color) -> some View {
        Text(verbatim: text)
            .foregroundColor(ink)
            // One line, truncated with "…" when the row is too narrow for it (ADEV-690). It used
            // to be `fixedSize()`, which squeezed whatever sat beside it instead: the card's date
            // wrapped one letter per line. A row of pills wraps through `FlowLayout`.
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
    }
}

/// A board-state chip (ADEV-753), iOS's task detail and the Mac's: the column the task is in is
/// solid accent with white text; the others are the theme's pill, so dark mode is never a row of
/// white chips.
enum StatusChipStyle {
    static func colors(selected: Bool, palette: AstridTokens.Palette) -> (fill: Color, text: Color) {
        selected ? (palette.accent, palette.accentText) : (palette.pillBg, palette.textPrimary)
    }
}

/// A card's "New question" badge (ADEV-538): the card's assignee owes an answer. Draws nothing
/// unless `TaskAttention` says the card carries an open question. iOS and Mac cards both use it.
/// Solid red with white text so it stands out from the card's other pills (Jon, ADEV-550).
struct BoardQuestionBadge: View {
    static let style = AstridPill.Style.solid(fill: Theme.error, text: Theme.onErrorFill)

    let task: Task
    /// The signed-in user, so the card's assignee reads "Waiting on you · {age}" (ADEV-671).
    var viewerId: String? = AuthManager.shared.userId

    var body: some View {
        if let text = TaskAttention.badge(for: task, viewerId: viewerId) {
            AstridPill(text: text, style: Self.style)
                .accessibilityLabel(Text(verbatim: text))
                .accessibilityIdentifier("board.card.newQuestion")
        }
    }
}

/// A board column header's badge (ADEV-166): the column's count, or Done's "15 ✓ This week" menu
/// label, as caption text in a soft capsule. iOS's design; the Mac board draws the same one.
struct BoardHeaderBadge<Content: View>: View {
    @ThemedPalette private var palette
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            #if os(macOS)
            .macFont(.caption)
            #else
            .font(Theme.Typography.caption1())
            #endif
            .foregroundColor(palette.textSecondary)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing4)
            .background(Capsule().fill(palette.bgTertiary))
            .contentShape(Capsule())
    }
}
