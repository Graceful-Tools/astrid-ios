import SwiftUI

/// A board state's symbol (ADEV-483): line art in the theme's muted ink, scalable. Doing's gear
/// turns slowly. Three symbols carry an accent on top of the art (ADEV-511): Ready's light is lit
/// green, Ideas' bulb glows yellow around a bright filament, and Waiting's sand falls. Everything
/// that moves stands still for anyone who asked for less motion. iOS and Mac draw this one view,
/// each at its own size (ADEV-490).
struct BoardColumnSymbolView: View {
    let symbol: BoardColumnSymbol
    let size: CGFloat
    /// The art's ink, when it is drawn on something other than the theme (the empty column's
    /// white badge, ADEV-527). Nil is the theme's muted ink.
    var ink: Color? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ThemedPalette private var palette

    var body: some View {
        if symbol.animates && !reduceMotion {
            // Slow movement needs no more than 30 frames a second, and on the Mac a project board
            // draws one symbol per row, all day (ADEV-490).
            TimelineView(.animation(minimumInterval: Self.frameInterval)) { context in
                frame(at: context.date)
            }
        } else {
            frame(at: nil)
        }
    }

    /// The symbol at a moment, or still when `date` is nil.
    private func frame(at date: Date?) -> some View {
        ZStack {
            if symbol.accent == .glowingBulb {
                BoardSymbolAccents.BulbGlow(colour: palette.warning, size: size)
            }
            glyph
                .rotationEffect(.degrees(symbol.turns ? date.map(Self.angle(at:)) ?? 0 : 0))
            if let accent = symbol.accent {
                BoardSymbolAccents.Overlay(
                    accent: accent,
                    size: size,
                    ink: ink ?? palette.textMuted,
                    lamp: palette.success,
                    filamentColour: palette.warning,
                    sandRemaining: date.map(BoardColumnSymbol.sandRemaining(at:)) ?? BoardColumnSymbol.stillSandRemaining
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var glyph: some View {
        Image(symbol.assetName)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(ink ?? palette.textMuted)
    }

    static let frameInterval: Double = 1.0 / 30

    /// One turn every `secondsPerTurn`, from the wall clock, so every Doing gear agrees.
    static let secondsPerTurn: Double = 8
    static func angle(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: secondsPerTurn) / secondsPerTurn * 360
    }
}

/// The parts of a board symbol drawn over its art (ADEV-511), in the art's own 24-unit square
/// (`BoardSymbols.xcassets`), scaled to the symbol's size.
enum BoardSymbolAccents {
    static let artUnits: CGFloat = 24

    // The hourglass, in art units: the glass's inner top and bottom, and the neck between them.
    static let glassTopY: CGFloat = 4
    static let neckY: CGFloat = 12
    static let glassBottomY: CGFloat = 20.5
    static let centreX: CGFloat = 12
    /// Half the glass's width per unit of height, near the neck, where the sand sits.
    static let topSlope: CGFloat = 0.8
    static let pileSlope: CGFloat = 1.1
    static let pileMaxHalfWidth: CGFloat = 3.8
    /// Room left above the top sand, and the full pile's height.
    static let topHeadroom: CGFloat = 1.5
    static let pileRoom: CGFloat = 4.2
    /// The gap between the top sand's point and the neck, and how round the pile is.
    static let apexGap: CGFloat = 0.6
    static let pileRound: CGFloat = 0.9
    /// The stream: a fine dotted line.
    static let streamWidth: CGFloat = 0.6
    static let streamDash: [CGFloat] = [0.8, 0.9]
    /// The filament's wire and its glow.
    static let filamentWidth: CGFloat = 1.2
    static let filamentGlow: CGFloat = 1.2

    struct Sand: Equatable {
        /// Height of the sand still in the top bulb, down to the neck.
        let topHeight: CGFloat
        /// Height of the pile in the bottom bulb, up from the bottom.
        let pileHeight: CGFloat
        /// Whether a stream joins the two.
        let streamFalls: Bool
    }

    /// The sand at a moment. A bulb's sand is a cone, so its volume goes with the height squared:
    /// the heights follow the square root of each bulb's share, and the top empties quickly at
    /// first and slowly at the end, as real sand does.
    static func sand(remaining: Double) -> Sand {
        let share = min(max(remaining, 0), 1)
        let topRoom = neckY - glassTopY - topHeadroom
        return Sand(topHeight: topRoom * CGFloat(share.squareRoot()),
                    pileHeight: pileRoom * CGFloat((1 - share).squareRoot()),
                    streamFalls: share > 0.001)
    }

    /// Ready's lamp and Ideas' filament: the bottom light of the three, and the filament inside the
    /// bulb between its two posts.
    static let lampCentre = CGPoint(x: 12, y: 17)
    static let lampRadius: CGFloat = 2.1
    static let filament: [CGPoint] = [
        CGPoint(x: 10.6, y: 16.2), CGPoint(x: 10.6, y: 12.2), CGPoint(x: 11.3, y: 10.8),
        CGPoint(x: 12, y: 12.2), CGPoint(x: 12.7, y: 10.8), CGPoint(x: 13.4, y: 12.2),
        CGPoint(x: 13.4, y: 16.2),
    ]
    static let bulbCentre = CGPoint(x: 12, y: 9.5)
    static let glowRadius: CGFloat = 10

    /// The yellow glow behind the bulb: drawn under the art, so the outline stays crisp.
    struct BulbGlow: View {
        let colour: Color
        let size: CGFloat
        var body: some View {
            let scale = size / artUnits
            RadialGradient(colors: [colour.opacity(Self.centreOpacity), colour.opacity(Self.edgeOpacity)],
                           center: UnitPoint(x: bulbCentre.x / artUnits, y: bulbCentre.y / artUnits),
                           startRadius: 0, endRadius: glowRadius * scale)
                .frame(width: size, height: size)
        }
        static let centreOpacity: Double = 0.6
        static let edgeOpacity: Double = 0
    }

    struct Overlay: View {
        let accent: BoardColumnSymbol.Accent
        let size: CGFloat
        let ink: Color
        let lamp: Color
        let filamentColour: Color
        let sandRemaining: Double

        var body: some View {
            Canvas { context, canvasSize in
                let scale = canvasSize.width / artUnits
                context.scaleBy(x: scale, y: scale)
                switch accent {
                case .greenLamp: drawLamp(in: &context)
                case .glowingBulb: drawFilament(in: &context)
                case .fallingSand: drawSand(in: &context)
                }
            }
            .frame(width: size, height: size)
        }

        private func drawLamp(in context: inout GraphicsContext) {
            let rect = CGRect(x: lampCentre.x - lampRadius, y: lampCentre.y - lampRadius,
                              width: lampRadius * 2, height: lampRadius * 2)
            var lit = context
            lit.addFilter(.shadow(color: lamp, radius: lampRadius))
            lit.fill(Path(ellipseIn: rect), with: .color(lamp))
        }

        private func drawFilament(in context: inout GraphicsContext) {
            var path = Path()
            path.addLines(filament)
            // Glowing twice over, so the wire reads as lit rather than as a yellow line.
            var bright = context
            bright.addFilter(.shadow(color: filamentColour, radius: filamentGlow))
            bright.addFilter(.shadow(color: filamentColour, radius: filamentGlow))
            bright.stroke(path, with: .color(filamentColour), style: StrokeStyle(lineWidth: filamentWidth, lineCap: .round, lineJoin: .round))
        }

        private func drawSand(in context: inout GraphicsContext) {
            let sand = BoardSymbolAccents.sand(remaining: sandRemaining)
            let shade = GraphicsContext.Shading.color(ink)
            let apex = neckY - apexGap
            if sand.topHeight > 0 {
                let surface = apex - sand.topHeight
                let half = sand.topHeight * topSlope
                var top = Path()
                top.move(to: CGPoint(x: centreX - half, y: surface))
                top.addLine(to: CGPoint(x: centreX + half, y: surface))
                top.addLine(to: CGPoint(x: centreX, y: apex))
                top.closeSubpath()
                context.fill(top, with: shade)
            }
            let peak = glassBottomY - sand.pileHeight
            if sand.pileHeight > 0 {
                let half = min(sand.pileHeight * pileSlope, pileMaxHalfWidth)
                var pile = Path()
                pile.move(to: CGPoint(x: centreX - half, y: glassBottomY))
                pile.addQuadCurve(to: CGPoint(x: centreX + half, y: glassBottomY),
                                  control: CGPoint(x: centreX, y: peak - sand.pileHeight * pileRound))
                pile.closeSubpath()
                context.fill(pile, with: shade)
            }
            if sand.streamFalls {
                var stream = Path()
                stream.move(to: CGPoint(x: centreX, y: neckY))
                stream.addLine(to: CGPoint(x: centreX, y: peak))
                context.stroke(stream, with: shade, style: StrokeStyle(lineWidth: streamWidth, lineCap: .round, dash: streamDash))
            }
        }
    }
}

/// The moving marker over an empty column's hi-fi frame (ADEV-604): Inbox's bulb blinks, Doing's
/// gear turns, Waiting's hourglass runs and turns over. The column draws the frame without its
/// marker and this lays the 3D sprites in the square the still frame has it painted in, so the
/// picture is the same one, moving, with nothing showing through. It replaces ADEV-527's flat
/// symbol on a white tile. Under reduced motion it holds the painted pose (the first sprite).
struct EmpathyMarkerView: View {
    let marker: EmpathyMarkerArt
    let artSize: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let side = artSize * marker.box.size
        Group {
            if reduceMotion {
                pose(at: nil)
            } else {
                TimelineView(.animation(minimumInterval: BoardColumnSymbolView.frameInterval)) { context in
                    pose(at: context.date)
                }
            }
        }
        .frame(width: side, height: side)
        .offset(x: artSize * marker.box.left, y: artSize * marker.box.top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The marker at a moment, or its still pose when `date` is nil.
    @ViewBuilder
    private func pose(at date: Date?) -> some View {
        switch marker.kind {
        case .gear:
            sprite(0).rotationEffect(.degrees(date.map(EmpathyMarkerMotion.gearAngle(at:)) ?? 0))
        case .hourglass:
            let pose = date.map(EmpathyMarkerMotion.hourglass(at:)) ?? EmpathyMarkerMotion.HourglassPose(sprite: 0, degrees: 0)
            sprite(pose.sprite).rotationEffect(.degrees(pose.degrees))
        case .bulb:
            ZStack {
                sprite(0)
                sprite(1).opacity(date.map(EmpathyMarkerMotion.bulbOffOpacity(at:)) ?? 0)
            }
        }
    }

    @ViewBuilder
    private func sprite(_ index: Int) -> some View {
        if marker.sprites.indices.contains(index) {
            Image(platformImage: marker.sprites[index]).resizable().scaledToFit()
        } else if let first = marker.sprites.first {
            Image(platformImage: first).resizable().scaledToFit()
        }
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
        if let symbol = BoardColumnSymbol.forColumn(id: column.id, kind: column.kind, name: column.name) {
            BoardColumnSymbolView(symbol: symbol, size: size)
                .padding(.leading, padding.leading)
                .padding(.trailing, padding.trailing)
        } else {
            Color.clear.frame(width: textInset, height: .zero)
        }
    }
}
