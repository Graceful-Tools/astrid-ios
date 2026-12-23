//  AstridPill.swift
//  The one pill (ADEV-166), on iOS and the Mac: text on a solid capsule. Every status pill on a row
//  or a card draws through this, so the capsule is stated once. It used to be tinted text on a 15%
//  wash of the same colour, which nobody could read on a dark card (ADEV-753, ADEV-1117).

import SwiftUI

struct AstridPill: View {
    /// The font comes from the caller (`.font` on iOS, `.macFont` on Mac), so the pill matches the
    /// metadata beside it.
    let text: String
    let style: Style

    /// The capsule's fill and its text. `ReadablePillTests` holds each pair to 4.5:1.
    struct Style: Equatable {
        let fill: Color
        let text: Color

        static func solid(fill: Color, text: Color) -> Style { Style(fill: fill, text: text) }
    }

    var body: some View {
        Text(verbatim: text)
            .foregroundColor(style.text)
            // One line, truncated with "…" when the row is too narrow for it (ADEV-690). It used
            // to be `fixedSize()`, which squeezed whatever sat beside it instead: the card's date
            // wrapped one letter per line. A row of pills wraps through `FlowLayout`.
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(Capsule().fill(style.fill))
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
