import SwiftUI

/// The completed date under a Done card's title, after a check ("✓ on Nov 19", `CompletedOnLabel`), drawn as the shared `AstridPill`
/// (ADEV-166) like the board-status pill a list row shows, in Done's colours. The font comes from the card (`.font` on iOS, `.macFont`
/// on Mac), so it matches the metadata beside it.
struct CompletedOnPill: View {
    @ThemedPalette private var palette
    let text: String

    init(text: String) { self.text = text }

    var body: some View {
        AstridPill(text: CompletedOnLabel.pillText(text), style: TaskBoardStatusPill.style(for: .done, palette: palette))
            .accessibilityLabel(CompletedOnLabel.accessibilityLabel(text))
            .accessibilityIdentifier("board.card.completedOn")
    }
}
