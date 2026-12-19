//  MacBoardColumn.swift
//  Astrid for Mac — one board column (ADEV-955), drawn by a list's board, a project's board rows
//  and a project's flat board. Its header (the state's symbol, the name, the count or Done's
//  window), the cards scrolling under a header that stays put, the empty column's art and message,
//  the add field at its foot, its panel and its drop target. iOS has one `BoardColumnView` for
//  lists and projects; the Mac had the column twice, and `MacProjectFlatBoardView` rewrote each
//  part of it, so a fix to one board's column had to be found again in the other.
//
//  The board decides what a card is and what a drop does; the column decides how a column looks.

#if os(macOS)
import SwiftUI

struct MacBoardColumn<Cards: View, Footer: View>: View {
    let column: ProjectBoardColumn
    /// How many cards it holds, for the header's count (Done: since `doneSince`).
    let count: Int
    /// Done's window (ADEV-131): its header is the menu that picks it.
    @Binding var doneSince: DoneSince
    let width: CGFloat
    /// What picks the empty column's art for the day; nil draws none.
    var artKey: String? = nil
    /// The empty column's message at the Mac's density, or text only (a project's short rows).
    var emptyDensity: EmptyStateDensity = .compact
    /// A card to scroll into view once the board has reached this column (ADEV-175, ADEV-833);
    /// `onScrolledTo` runs when the scroll ends, with the card's id.
    var scrollTarget: String? = nil
    var onScrolledTo: (String) -> Void = { _ in }
    /// A card's id dropped on the column; true when it was taken. A list dragged from the sidebar
    /// is never handed over (web `PROJECT_BOARD_LIST_DRAG_TYPE`).
    let onDrop: (String) -> Bool
    @ViewBuilder let cards: () -> Cards
    /// The add field. Drawn only where a card may be born (`MacProjectViewPlan.columnAdds`):
    /// never on Done, as on iOS (`BoardColumnView.shouldShowFooter`, ADEV-60).
    @ViewBuilder let footer: () -> Footer

    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    /// The cached hi-fi empathy frame for an empty column (ADEV-127).
    @ObservedObject private var empathyArt = EmpathyArtService.shared
    @State private var isDropTarget = false

    /// A column's panel, tinted while a card is dragged over it.
    static func background(isDropTarget: Bool) -> some View {
        RoundedRectangle(cornerRadius: AstridTokens.Layout.Compact.boardColumnRadius)
            .fill(isDropTarget ? Theme.accent.opacity(0.15) : Theme.bgTertiary.opacity(0.4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AstridTokens.Layout.Compact.boardColumnHeaderPaddingBottom) {
            header
            // The CARDS scroll, not the board, so the header and the add field stay put (task e508ae5b).
            // Lazy, because a column is exactly the place a list gets long.
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: AstridTokens.Layout.Compact.boardCardGap) {
                        cards()
                    }
                    if count == 0 { empty }
                }
                .macScrollBars(showScrollBars)
                .scrollContentBackground(.hidden)
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(MacMotion.medium, completionCriteria: .logicallyComplete) {
                        proxy.scrollTo(target, anchor: .center)
                    } completion: {
                        onScrolledTo(target)
                    }
                }
            }
            // The room left between the header and the add field.
            .frame(maxHeight: .infinity)
            if MacProjectViewPlan.columnAdds(column) { footer() }
        }
        .padding(AstridTokens.Layout.Compact.boardColumnBodyPaddingX)
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Self.background(isDropTarget: isDropTarget))
        .animation(MacMotion.fast, value: isDropTarget)   // drop-target highlight eases (4c7b9f08)
        .dropDestination(for: String.self) { payloads, _ in
            guard let taskId = payloads.first, ProjectBoardListDrag.listId(from: taskId) == nil else { return false }
            return onDrop(taskId)
        } isTargeted: { isDropTarget = $0 }
    }

    /// iOS's header (ADEV-483, ADEV-490): the state's symbol centred over the cards' controls, the
    /// title at the cards' text column, the count on the right — or, on Done, the menu that picks how
    /// far back it goes (ADEV-131, ADEV-134), in iOS's capsule (ADEV-166).
    private var header: some View {
        HStack(alignment: .center, spacing: .zero) {
            BoardColumnHeaderLeading(column: column,
                                     size: BoardColumnGeometry.Compact.symbolSize,
                                     padding: BoardColumnGeometry.Compact.headerSymbolPadding,
                                     textInset: BoardColumnGeometry.Compact.textInset)
            HStack {
                Text(column.name).macFont(.headline).foregroundStyle(Theme.textSecondary)
                Spacer()
                if column.kind == .done {
                    DoneSinceMenu(since: $doneSince, count: count) { text in
                        BoardHeaderBadge {
                            HStack(spacing: Theme.spacing4) {
                                Text(verbatim: text)
                                Image(systemName: "chevron.down").imageScale(.small)
                            }
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                } else {
                    BoardHeaderBadge { Text(verbatim: "\(count)") }
                }
            }
        }
        .help(column.description)
    }

    /// An empty column says something about its own state, as on iOS (ADEV-81): the day's hi-fi art,
    /// once cached, and over it its moving marker (ADEV-604).
    private var empty: some View {
        let art = empathyArt.art(listId: artKey, column: column)
        return AstridSpeechBubble(message: BoardColumnEmptyMessage.decide(column).text,
                                  character: art?.image, density: emptyDensity, marker: art?.marker,
                                  messageIdentifier: "board.column.empty.\(column.id)")
            .padding(.leading, emptyDensity == .textOnly ? 0 : Theme.spacing16)
            .padding(.vertical, Theme.spacing8)
    }
}
#endif
