import SwiftUI

/// A board state's symbol (ADEV-483): monochrome line art in the theme's muted ink, scalable.
/// Doing's gear turns slowly, and stands still for anyone who asked for less motion. iOS and Mac
/// draw this one view, each at its own size (ADEV-490).
struct BoardColumnSymbolView: View {
    let symbol: BoardColumnSymbol
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ThemedPalette private var palette

    var body: some View {
        if symbol.turns && !reduceMotion {
            // A slow turn needs no more than 30 frames a second, and on the Mac a project board
            // draws one gear per row, all day (ADEV-490).
            TimelineView(.animation(minimumInterval: Self.frameInterval)) { context in
                glyph.rotationEffect(.degrees(Self.angle(at: context.date)))
            }
        } else {
            glyph
        }
    }

    private var glyph: some View {
        Image(symbol.assetName)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(palette.textMuted)
            .accessibilityHidden(true)
    }

    static let frameInterval: Double = 1.0 / 30

    /// One turn every `secondsPerTurn`, from the wall clock, so every Doing gear agrees.
    static let secondsPerTurn: Double = 8
    static func angle(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: secondsPerTurn) / secondsPerTurn * 360
    }
}

/// A column header's leading slot (ADEV-483): the state's symbol centred over the cards' controls,
/// or the same width left empty for a custom column, so the title starts at the text column
/// either way. Shared by iOS and Mac (ADEV-490).
struct BoardColumnHeaderLeading: View {
    let column: ProjectBoardColumn
    let size: CGFloat
    let padding: (leading: CGFloat, trailing: CGFloat)
    let textInset: CGFloat

    var body: some View {
        if let symbol = BoardColumnSymbol.forColumn(id: column.id, kind: column.kind) {
            BoardColumnSymbolView(symbol: symbol, size: size)
                .padding(.leading, padding.leading)
                .padding(.trailing, padding.trailing)
        } else {
            Color.clear.frame(width: textInset, height: .zero)
        }
    }
}
