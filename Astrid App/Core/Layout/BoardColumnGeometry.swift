import CoreGraphics
import Foundation

/// Where things sit across a board column, so the board lines up with the list header above it
/// (ADEV-483, after ADEV-454's `RowTextColumn` for the list).
///
/// A column's edge is where the list's card edge is: both sit `boardColumnGap / 2` (8) in from
/// the screen. From that edge the list puts its control column at `row-padding-x` and its text at
/// `RowTextColumn.textInset`. The board used to add its 6pt wall and 6pt body padding on top of a
/// 10pt card padding, so every checkbox sat 6pt right of the hamburger and every card title 6pt
/// right of the list title, and the column titles started 12pt in, nowhere near either.
///
/// Now every leading inset on the board is derived from those two columns:
/// - a card's leading padding is what is left of `row-padding-x` after the wall and the body;
/// - the column header centres its state symbol in the control column and starts its title at
///   the text column, exactly as the list header does with the hamburger;
/// - the add-task footer starts its control at `row-padding-x`, as the list's quick add does.
enum BoardColumnGeometry {
    static let wall: CGFloat = AstridTokens.Layout.Comfortable.boardColumnWall
    static let bodyPaddingX: CGFloat = AstridTokens.Layout.Comfortable.boardColumnBodyPaddingX

    /// How far a card's edge sits in from the column's edge, on either side: the wall plus the
    /// body padding. A thinner wall widens the card on both sides (ADEV-806); since ADEV-864 there
    /// is no wall and the body padding is `row-padding-x − row-gap`, so the card's leading padding
    /// equals the gap after the checkbox.
    static var cardEdgeInset: CGFloat { wall + bodyPaddingX }

    /// A card's leading padding: the control lands at `row-padding-x` from the column edge.
    static var cardLeadingPadding: CGFloat { max(0, RowTextColumn.paddingX - cardEdgeInset) }

    /// The state symbol's square, the same as the iOS hamburger it echoes
    /// (`HamburgerMenuIcon.size`, which this shared file cannot see; a test holds them equal).
    static let symbolSize: CGFloat = 24

    /// Padding either side of the header's state symbol: centred over the checkboxes, with the
    /// title starting at the text column.
    static var headerSymbolPadding: (leading: CGFloat, trailing: CGFloat) {
        RowTextColumn.centeringInLeadingColumn(width: symbolSize)
    }

    /// The add-task footer's leading padding: its control starts where the cards' do.
    static var footerLeadingPadding: CGFloat { RowTextColumn.paddingX }

    // MARK: Measured from the column's leading edge, for the tests and the design register

    /// Centre of a card's leading control.
    static var cardControlCentre: CGFloat {
        wall + bodyPaddingX + cardLeadingPadding + RowTextColumn.control / 2
    }

    /// Where a card's title starts.
    static var cardTextStart: CGFloat {
        wall + bodyPaddingX + cardLeadingPadding + RowTextColumn.control + RowTextColumn.gap
    }

    /// The Mac's board (ADEV-490), at its density. The Mac has no list header above the board to
    /// line up with, so the columns come from the card itself, measured from the column's content
    /// edge (inside its body padding), which the header, the cards and the add field share.
    enum Compact {
        static let cardPadding: CGFloat = AstridTokens.Layout.Compact.boardCardPaddingX
        /// The card's leading control (`MacTaskVisuals.detailCheckboxSize`; a test holds them equal).
        static let control: CGFloat = AstridTokens.Size.Compact.leadingControlDetail
        static let gap: CGFloat = Theme.spacing8
        /// The state symbol's square: a row checkbox, inside the card control's column.
        static let symbolSize: CGFloat = AstridTokens.Size.Compact.leadingControl

        /// Where a card's title, and so the column's title, starts.
        static var textInset: CGFloat { cardPadding + control + gap }

        /// Padding either side of the symbol: centred over the controls, title at `textInset`.
        static var headerSymbolPadding: (leading: CGFloat, trailing: CGFloat) {
            let slack = (control - symbolSize) / 2
            return (cardPadding + slack, gap + slack)
        }
    }
}

/// The symbol in a board column's header (ADEV-483): one per state, monochrome line art in the
/// asset catalog (`board-state-*`), drawn in the theme's ink. A custom column has none.
enum BoardColumnSymbol: String, CaseIterable, Equatable {
    case ideas, ready, doing, waiting, testing, results, done

    /// Inbox is Ideas (a light bulb), Ready a green light, Doing a turning gear, Waiting an
    /// hourglass, Pending results A|B, Done a check mark. A testing or experimenting column
    /// someone added is an arrow forking two ways (ADEV-817), by the same loose name rule (or,
    /// without a name, its role) that gives it the deciding art when empty (ADEV-604).
    static func forColumn(id: String, kind: ProjectBoardColumnKind, name: String? = nil) -> BoardColumnSymbol? {
        switch kind {
        case .inbox: return .ideas
        case .done: return .done
        case .status:
            switch id {
            case "ready": return .ready
            case "doing": return .doing
            case "waiting": return .waiting
            case GoalSignalsWording.resultsColumnRole: return .results
            default:
                return EmpathyArt.isDecidingColumnName(name) || EmpathyArt.isDecidingColumnName(id) ? .testing : nil
            }
        }
    }

    var assetName: String { "board-state-\(rawValue)" }

    /// Doing turns (unless the person asked for less motion).
    var turns: Bool { self == .doing }

    /// What is drawn over the line art (ADEV-511, Jon on ADEV-490): Ready's light is lit green,
    /// Ideas' bulb glows yellow around a bright filament, and Waiting's sand falls. The art keeps
    /// the outlines; the colour and the movement are drawn on top, from the theme's tokens.
    enum Accent: Equatable { case greenLamp, glowingBulb, fallingSand }
    var accent: Accent? {
        switch self {
        case .ready: return .greenLamp
        case .ideas: return .glowingBulb
        case .waiting: return .fallingSand
        case .doing, .testing, .results, .done: return nil
        }
    }

    /// Moves on the clock: Doing's gear and Waiting's sand. Both stand still under reduced motion.
    var animates: Bool { turns || accent == .fallingSand }

    /// One glass of sand runs through every `secondsPerGlass`, from the wall clock so every
    /// hourglass agrees. The share still in the top bulb: 1 as a glass starts, falling to 0.
    static let secondsPerGlass: Double = 6
    static func sandRemaining(at date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: secondsPerGlass) / secondsPerGlass
        return 1 - phase
    }
    /// What a still hourglass shows (reduced motion): half run through.
    static let stillSandRemaining: Double = 0.5
}
