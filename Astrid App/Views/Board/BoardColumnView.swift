import SwiftUI
import UniformTypeIdentifiers

/// Collects each card's vertical extent in the column's coordinate space so
/// the drop handler can resolve a release point to a slot.
private struct BoardCardSlotsKey: PreferenceKey {
    static var defaultValue: [BoardCardSlot] { [] }
    static func reduce(value: inout [BoardCardSlot], nextValue: () -> [BoardCardSlot]) {
        value.append(contentsOf: nextValue())
    }
}

/// The column's origin in global space, so a drag point reported in column
/// coordinates can be placed on the board.
private struct BoardColumnOriginKey: PreferenceKey {
    static var defaultValue: CGPoint { .zero }
    static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) {
        value = nextValue()
    }
}

/// The column's single drop target.
///
/// A `DropDelegate` rather than `.dropDestination` because it reports the
/// drag's live LOCATION (`dropUpdated`), not just a hovering flag — and the
/// location is the whole fix: it's what lets any point in the column resolve to
/// the slot the user is aiming at.
private struct BoardColumnDropDelegate: DropDelegate {
    let slots: [BoardCardSlot]
    @Binding var hoveringIndex: Int?
    @Binding var isTargeted: Bool
    /// Reports the drag point in GLOBAL coordinates (nil once the drag leaves
    /// or lands) so the board can auto-advance columns at its edges.
    let onDragMoved: (CGPoint?) -> Void
    /// The column's origin in global space, for that conversion.
    let columnOrigin: CGPoint
    let onDrop: (BoardCardPayload, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [BoardCardPayload.contentType])
    }

    func dropEntered(info: DropInfo) {
        isTargeted = true
        track(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        track(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
        hoveringIndex = nil
        onDragMoved(nil)
    }

    func performDrop(info: DropInfo) -> Bool {
        let index = boardDropInsertionIndex(dropY: info.location.y, slots: slots)
        isTargeted = false
        hoveringIndex = nil
        onDragMoved(nil)

        guard let provider = info.itemProviders(for: [BoardCardPayload.contentType]).first else {
            return false
        }
        provider.loadDataRepresentation(
            forTypeIdentifier: BoardCardPayload.contentType.identifier
        ) { data, _ in
            guard let data, let payload = try? BoardCardPayload(data: data) else { return }
            DispatchQueue.main.async { onDrop(payload, index) }
        }
        return true
    }

    private func track(_ info: DropInfo) {
        let index = boardDropInsertionIndex(dropY: info.location.y, slots: slots)
        if hoveringIndex != index {
            withAnimation(ReducedMotion.standardSpring()) {
                hoveringIndex = index
            }
        }
        onDragMoved(CGPoint(x: columnOrigin.x + info.location.x,
                            y: columnOrigin.y + info.location.y))
    }
}

/// One board column: header + scrollable card list + inline "Add task"
/// footer.
///
/// Drag-drop uses a custom `.draggable` + a column-wide `DropDelegate` (not
/// List + `.onMove`) so a card can be dragged ACROSS columns — which is the
/// board's whole point. List's `.onMove` captures the long-press
/// gesture exclusively and blocks `.draggable` from escaping the list
/// bounds.
///
/// The column has exactly ONE drop target, covering header, cards, gaps and
/// footer alike; the release point is resolved against the cards' measured
/// frames by `boardDropInsertionIndex`. It used to scatter a target per card
/// plus a column-wide fallback pinned to index 0, so every uncovered point —
/// the 6pt gaps, the header, the footer — silently sent the card to the top
/// (task 2b2c9ee2).
///
/// To kill the "card refreshes after drop" flicker, the column keeps
/// a **local** `@State pendingTaskOrder` that survives parent
/// re-renders. While it's non-empty, the column uses it instead of
/// the parent's `tasks` ordering. As soon as the server PUT lands and
/// the parent's `tasks` arrives in the same order, the override
/// auto-clears. This mirrors the trick `List.onMove` uses internally:
/// the visual order is owned by the row container, not by the
/// upstream data source, until the data source catches up.
struct BoardColumnView: View {
    @Environment(\.colorScheme) var colorScheme
    @ThemedPalette private var palette
    @AppStorage("themeMode") private var themeMode: String = "ocean"
    /// The cached hi-fi empathy frame, when there is one (ADEV-127).
    @ObservedObject private var empathyArt = EmpathyArtService.shared

    let column: ProjectBoardColumn
    let tasks: [Task]
    /// The project's regular (domain) list — used by the inline footer
    /// so newly-added tasks land in the right list. Nil hides the footer.
    let selectedList: TaskList?
    /// Whether the board is `selectedList`'s own, so its chip is noise on every card. A project
    /// board (ADEV-765) only adds new tasks there: the core already chose each card's chips.
    var conveysSelectedList: Bool = true
    /// Parent callback: persist the drop. `index` is the desired slot
    /// in the column AFTER the drop (0 = top; tasks.count = end).
    let onDropAt: (BoardCardPayload, Int) -> Void
    /// A card was tapped: open its details — on iPad the panel beside the card, on iPhone the
    /// push (`BoardCardCallout.route`). The card never opens inline any more (AITD-679).
    var onOpenCard: ((Task) -> Void)?
    /// The task currently open in the detail panel (for the selected highlight).
    var selectedTaskId: String?
    /// Live drag point in global coordinates while a card hovers this column
    /// (nil when it leaves or lands). The board uses it to auto-advance columns
    /// when the drag reaches its edges — task 233ec244.
    var onDragMoved: ((CGPoint?) -> Void)?
    /// Pull-to-refresh for this column's cards (AITD-670) — the same refresh the list's pull
    /// runs. Nil leaves the column without one.
    var onRefresh: (() async -> Void)?

    @State private var isTargeted = false
    /// Insertion index the drag is currently aiming at, if any. Drives the
    /// drop indicator.
    @State private var hoveringIndex: Int?
    /// Card extents in this column's coordinate space, reported by the cards
    /// as they lay out.
    @State private var slotFrames: [BoardCardSlot] = []
    /// This column's origin in global space, for converting the drag point.
    @State private var columnOrigin: CGPoint = .zero
    /// Local override for this column's task order. Set on drop so
    /// the user sees the card land at its final slot immediately;
    /// auto-cleared once the parent's `tasks` prop catches up.
    @State private var pendingTaskOrder: [String] = []

    /// How far back the Done column goes (ADEV-131): the board's, which asks the core for exactly
    /// those cards (ADEV-140) and keeps it per person and list.
    @Binding var doneSince: DoneSince

    /// A section per list inside the column (ADEV-763): a project board sorted by List, on a phone.
    /// nil for an ordinary column. With sections, `tasks` is ignored for drawing: the cards are the
    /// sections' in order, and a card in two lists appears in both.
    var sections: [BoardColumnSections.Section]? = nil

    /// A project's lists for the footer's quick-add sheet, and where a pick goes (ADEV-927): the
    /// board's "+ Add task" is the list view's composer, List row included. Empty on a list board.
    var listChoices: [TaskList] = []
    var onChooseList: ((String) -> Void)? = nil

    /// The board's selection by long press (ADEV-1439), shared by all its columns. nil: a card's
    /// long press only drags it, and its menu stays.
    var touch: TouchSelectionScope? = nil

    /// Done keeps only what finished since `doneSince`.
    private func keepForColumn(_ tasks: [Task]) -> [Task] {
        Self.kept(tasks, in: column, since: doneSince)
    }

    /// The cards a column draws of the ones it was given: the board's selection asks too.
    static func kept(_ tasks: [Task], in column: ProjectBoardColumn, since: DoneSince) -> [Task] {
        column.kind == .done ? since.filter(tasks) : tasks
    }

    /// The sections' cards and where each section starts, after Done's window.
    private var sectioned: (tasks: [Task], starts: [Int: String])? {
        sections.map { BoardColumnSections.flatten($0, keep: keepForColumn) }
    }

    /// The column's cards: the core's, and on Done only those finished since `doneSince`.
    private var columnTasks: [Task] {
        sectioned?.tasks ?? keepForColumn(tasks)
    }

    private var effectiveTheme: String {
        ThemeMode.resolvedName(themeMode, colorScheme: colorScheme)
    }

    /// The column's "frame" surface — the rounded outer rectangle. The
    /// header strip and the add-task footer are this one colour showing
    /// through; there are no side walls since ADEV-864.
    ///
    /// This is the *elevated* tier — it matches the card surface, and
    /// contrasts with the recessed `interiorColor` well. (Ocean already
    /// worked this way: white frame, cyan well.) On dark/light the
    /// frame previously sat one tier off the interior, which was barely
    /// distinguishable.
    private var frameColor: Color {
        switch effectiveTheme {
        case "ocean": return Color.white.opacity(0.8)
        case "dark":  return Theme.Dark.headerBg
        default:      return Theme.bgPrimary
        }
    }

    /// The recessed interior "well" behind the cards, the column's full
    /// width (ADEV-864). A distinct
    /// tier from the frame/card surface so cards and borders are
    /// clearly visible against it.
    private var interiorColor: Color {
        switch effectiveTheme {
        case "ocean": return Theme.Ocean.bgPrimary
        case "dark":  return Theme.Dark.bgPrimary
        default:      return Theme.bgTertiary
        }
    }

    /// The column's own coordinate space. Card frames and the drag location are
    /// both measured in it, so they can be compared directly — and because it
    /// scrolls with the cards, the comparison stays right mid-scroll.
    private var columnSpaceName: String { "board-column-\(column.id)" }

    /// List ids the board context already conveys on each card: the project's
    /// domain list, because the whole board lives inside it. Hidden from chip
    /// rendering on each row.
    ///
    /// This used to also carry the column's status list id — the column header
    /// IS the status name, so the chip was noise. There is no such list any more
    /// (task e5c74b5e): a column is a role, and a card's status is its
    /// `statusRole`, never a membership.
    private var rowHiddenListIds: Set<String> {
        guard conveysSelectedList, let domainListId = selectedList?.id else { return [] }
        return [domainListId]
    }

    private var shouldShowFooter: Bool {
        Self.showsFooter(column: column, list: selectedList, listChoices: listChoices,
                         currentUserId: AuthManager.shared.userId,
                         feedbackListId: ServerCapabilityService.shared.capabilities.brand.feedbackListId)
    }

    /// Whether a column draws its "+ Add task" (ADEV-962): never on Done, never without a list to
    /// add to, and only where the composer's gate lets this person add — a read-only list's column
    /// has no footer, and nothing says why.
    static func showsFooter(column: ProjectBoardColumn, list: TaskList?, listChoices: [TaskList],
                            currentUserId: String?, feedbackListId: String?) -> Bool {
        column.kind != .done && list != nil
            && ComposerRule.mayAdd(on: list, choosingFrom: listChoices,
                                   currentUserId: currentUserId, feedbackListId: feedbackListId)
    }

    /// The tasks to render, honoring the local `pendingTaskOrder`
    /// override if one is in effect. Unknown ids in the override are
    /// dropped; tasks not yet in the override (e.g. just-arrived
    /// cross-column drops) are appended in their parent order.
    private var displayedTasks: [Task] {
        let tasks = columnTasks
        // A sectioned column can hold one task twice, which the override can't (ADEV-763).
        guard !pendingTaskOrder.isEmpty, sections == nil else { return tasks }
        let byId = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        var seen = Set<String>()
        var result: [Task] = []
        for id in pendingTaskOrder {
            if let task = byId[id], !seen.contains(id) {
                result.append(task)
                seen.insert(id)
            }
        }
        for task in tasks where !seen.contains(task.id) {
            result.append(task)
        }
        return result
    }

    /// The open task, and whether its card is in this column (`column.id`) or elsewhere ("").
    private var selectedCardSpot: BoardCardCallout.Spot? {
        guard let selectedTaskId else { return nil }
        return .init(taskId: selectedTaskId,
                     columnId: tasks.contains { $0.id == selectedTaskId } ? column.id : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { cardsProxy in
            ScrollView {
                LazyVStack(spacing: AstridTokens.Layout.Comfortable.boardCardGap) {
                    // Keyed by slot, not task: with sections a card in two lists is two rows (ADEV-763).
                    ForEach(Array(BoardColumnSections.slots(tasks: displayedTasks,
                                                            starts: sectioned?.starts ?? [:]).enumerated()),
                            id: \.element.id) { index, slot in
                        if let header = slot.header { sectionHeader(header) }
                        cardSlot(for: slot.task, at: index)
                    }
                    appendSlot
                }
                .padding(.horizontal, AstridTokens.Layout.Comfortable.boardColumnBodyPaddingX)
                .padding(.vertical, AstridTokens.Layout.Comfortable.boardColumnBodyPaddingY)
                .animation(ReducedMotion.standardSpring(),
                           value: displayedTasks.map { $0.id })
                .animation(ReducedMotion.standardSpring(),
                           value: hoveringIndex)
            }
            // The open card arriving in this column — completed into Done, marked to-do out of it
            // — scrolls into view, so the panel's arrow has a card to point at (ADEV-175).
            .onChange(of: selectedCardSpot) { old, new in
                guard let moved = BoardCardCallout.moved(from: old, to: new),
                      moved.columnId == column.id else { return }
                withAnimation(ReducedMotion.standardSpring()) {
                    cardsProxy.scrollTo(moved.taskId, anchor: .center)
                }
            }
            } // ScrollViewReader
            // The pull lives on the column's own vertical scroll, never the board's page, so the
            // carousel cannot bounce on a refresh control while swiping columns (AITD-670).
            .modifier(ConditionalRefreshable(action: onRefresh))
            .frame(minHeight: 160)
            // The interior runs edge to edge, between the frame-coloured header and footer: no
            // side walls ("rails"), so the cards are wider (ADEV-864).
            .background(interiorColor)
            // The token is 0; kept so the drawing and `BoardColumnGeometry`'s sums agree.
            .padding(.horizontal, BoardColumnGeometry.wall)

            // The selection bar at the foot of the board takes the composers' place (ADEV-1439).
            if shouldShowFooter, touch?.isActive != true {
                footer
            }
        }
        // The whole column is the white frame; the header, side
        // borders and footer are all this one surface.
        .background(
            RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.boardColumnRadius)
                .fill(frameColor)
        )
        .clipShape(RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.boardColumnRadius))
        .overlay(
            // Accent ring only while a drag is hovering — the resting
            // frame is the column background itself, not an overlay.
            RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.boardColumnRadius)
                .strokeBorder(isTargeted ? Color.accentColor : Color.clear,
                              lineWidth: AstridTokens.Layout.Comfortable.boardDropRing)
        )
        // The drop indicator, drawn OVER the cards rather than inserted
        // between them. As a sibling in the card stack it pushed the hovered
        // card down and out from under the pointer, which ended the hover,
        // which hid the indicator, which moved the card back — the flicker
        // reported as "finiky" (task 2b2c9ee2).
        .overlay(alignment: .top) { dropIndicator }
        .coordinateSpace(name: columnSpaceName)
        // Collect the card frames the drop resolution needs, and this column's
        // global origin so the board can locate the drag across columns.
        .onPreferenceChange(BoardCardSlotsKey.self) { frames in
            slotFrames = frames.sorted { $0.minY < $1.minY }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: BoardColumnOriginKey.self,
                                       value: proxy.frame(in: .global).origin)
            }
        )
        .onPreferenceChange(BoardColumnOriginKey.self) { columnOrigin = $0 }
        // ONE drop target for the whole column — header, cards, gaps and
        // footer alike. Every point resolves to a slot.
        .contentShape(RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.boardColumnRadius))
        .onDrop(of: [BoardCardPayload.contentType],
                delegate: BoardColumnDropDelegate(
                    slots: slotFrames,
                    hoveringIndex: $hoveringIndex,
                    isTargeted: $isTargeted,
                    onDragMoved: { onDragMoved?($0) },
                    columnOrigin: columnOrigin,
                    onDrop: { payload, index in handleDrop(payload: payload, at: index) }
                ))
        // Auto-clear the local override once the parent's tasks have
        // caught up to the pending order. Comparing id-arrays directly
        // avoids holding the override stale forever in edge cases.
        .onChange(of: tasks.map { $0.id }) { _, newIds in
            if !pendingTaskOrder.isEmpty {
                let pendingTrimmed = pendingTaskOrder.filter { Set(newIds).contains($0) }
                if pendingTrimmed == newIds {
                    pendingTaskOrder = []
                }
            }
        }
    }

    /// The "+ Add task" footer: each platform's composer, born in this column.
    ///
    /// Flush footer: full column width, transparent — the column frame provides the white surface
    /// behind it. No `additionalListIds`: quick-adding into a column used to attach the column's
    /// status list, which is now a deleted row — and one dangling id fails the whole create (task
    /// e5c74b5e). The column id IS the role, so `statusRole` carries all of it.
    @ViewBuilder
    private var footer: some View {
        #if os(iOS)
        QuickAddTaskView(
            selectedList: selectedList,
            surface: listChoices.isEmpty ? .boardColumn : .projectBoardColumn,
            statusRole: column.id,
            listChoices: listChoices,
            onChooseList: onChooseList
        )
        #else
        MacQuickAddBar(selectedListId: selectedList?.id,
                       selectionIsVirtual: false,
                       list: selectedList,
                       column: column,
                       style: .boardColumn,
                       onOpen: onOpenCard,
                       listChoices: listChoices,
                       onChooseList: onChooseList)
        #endif
    }

    /// The drop indicator: a line at the slot the drag is aiming at, positioned
    /// from the cards' measured frames so it costs the layout nothing.
    @ViewBuilder
    private var dropIndicator: some View {
        if let hoveringIndex, !slotFrames.isEmpty {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 3)
                .padding(.horizontal, 14)
                .offset(y: boardDropIndicatorOffset(forInsertionIndex: hoveringIndex,
                                                    slots: slotFrames) - 1.5)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    /// One card. Long-press to drag; the column's single drop target decides
    /// where a release lands. The card reports its own extent so it can.
    @ViewBuilder
    private func cardSlot(for task: Task, at index: Int) -> some View {
        // The card and nothing beside it (ADEV-752, `nothing-below-board-cards`): every note is on the
        // card's meta row (`BoardCardMeta`) or inside `BoardTaskCardView`, never under it. The Pending
        // results column's experiment lines draw inside the card (ADEV-323).
        BoardTaskCardView(task: task, hiddenListIds: rowHiddenListIds,
                          isSelected: task.id == selectedTaskId || touch?.contains(task.id) == true,
                          showsResults: column.id == GoalSignalsWording.resultsColumnRole,
                          longPressSelects: touch != nil)
            // A tap opens the details the way a list row does — the panel beside the card on
            // iPad, the push on iPhone — never inline in the column (AITD-679). The leading control
            // inside the card intercepts its own taps first, so picking a status doesn't also open
            // the card.
            .modifier(BoardCardCalloutAnchor(taskId: task.id,
                                             isSelected: task.id == selectedTaskId, touch: touch) {
                // A Doing card an agent is on opens at its pickup comment (ADEV-723).
                TaskCommentFocus.request(for: task)
                if let onOpenCard {
                    onOpenCard(task)
                } else {
                    // The Mac has no presenter: its board always passes `onOpenCard`.
                    #if os(iOS)
                    TaskPresenter.shared.showTask(task)
                    #endif
                }
            })
            .draggable(BoardCardPayload(taskId: task.id)) {
                Text(task.title)
                    .font(.body)
                    .padding(12)
                    .frame(maxWidth: 260, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.boardCardRadius)
                            .fill(Color.platformBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.boardCardRadius)
                            .stroke(Color.platformSeparator, lineWidth: 0.5)
                    )
                    .opacity(0.92)
            }
            .background(
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .named(columnSpaceName))
                    Color.clear.preference(
                        key: BoardCardSlotsKey.self,
                        value: [BoardCardSlot(taskId: task.id,
                                              minY: frame.minY,
                                              maxY: frame.maxY)]
                    )
                }
            )
    }

    /// A list's name above its cards in a sectioned column (ADEV-763), as a list view's section
    /// header names its list.
    private func sectionHeader(_ title: String) -> some View {
        Text(verbatim: title)
            .font(Theme.Typography.footnote())
            .fontWeight(.semibold)
            .foregroundColor(palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.spacing8)
            .accessibilityAddTraits(.isHeader)
    }

    /// Empty-column placeholder message, in Astrid's voice but about THIS
    /// column's state — Waiting, Doing, Ready… (ADEV-81).
    private var emptyColumnMessage: String {
        BoardColumnEmptyMessage.decide(column).text
    }

    /// Breathing room under the last card. Releases here resolve to "append"
    /// through the column's single drop target — the empty-state art is all
    /// this view is still responsible for.
    @ViewBuilder
    private var appendSlot: some View {
        ZStack(alignment: .top) {
            if displayedTasks.isEmpty && !isTargeted {
                // Same EmptyStateView (Astrid + speech bubble) the flat
                // list view uses — board columns get the same friendly
                // empty state instead of a bare "No tasks" label.
                // The frame, and over it its moving marker when it has one (ADEV-604).
                let art = empathyArt.art(listId: selectedList?.id, column: column)
                EmptyStateView(message: emptyColumnMessage, character: art?.image, marker: art?.marker)
                    .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, minHeight: displayedTasks.isEmpty ? AstridTokens.Layout.Comfortable.emptyColumnMinHeight : 24)
        .allowsHitTesting(false)
    }

    /// On drop: update the local override immediately so the card
    /// shows up at its final slot without waiting for the server PUT
    /// (no flicker), then notify the parent so the persistence layer
    /// fires.
    ///
    /// Works for both intra-column drops (taskId already in `tasks`)
    /// and cross-column drops (taskId arriving from a sibling column —
    /// will land in `tasks` once `taskService.updateTask` propagates).
    private func handleDrop(payload: BoardCardPayload, at index: Int) {
        let taskId = payload.taskId

        // Snapshot the current displayed order, remove the dragged id
        // if present, then insert it at the target slot. The clamp
        // handles index == displayedTasks.count (append at end).
        var newIds = displayedTasks.map { $0.id }.filter { $0 != taskId }
        let target = max(0, min(index, newIds.count))
        newIds.insert(taskId, at: target)

        // A sectioned column draws what the parent sends: its order is the lists' own (ADEV-763).
        if sections == nil {
            withAnimation(ReducedMotion.standardSpring()) {
                pendingTaskOrder = newIds
            }
        }

        onDropAt(payload, index)
    }

    /// Task-count pill — the shared board header badge (ADEV-166), the same capsule the Mac board
    /// and the Done menu use.
    @ViewBuilder
    private var countBadge: some View {
        BoardHeaderBadge { Text(verbatim: "\(BoardColumnSections.cardCount(displayedTasks))") }
    }

    /// The header: the state's symbol centred over the cards' checkboxes and the title starting
    /// at the cards' text column, the way the list header places its hamburger and title
    /// (ADEV-483). A custom column has no symbol and keeps the same text column. The symbol is
    /// centred in the title's own row, so it follows the title at every text size (ADEV-490).
    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            // No stack spacing: the symbol's own padding is the gap, so the title lands exactly
            // on the text column.
            HStack(alignment: .center, spacing: .zero) {
                BoardColumnHeaderLeading(column: column,
                                         size: BoardColumnGeometry.symbolSize,
                                         padding: BoardColumnGeometry.headerSymbolPadding,
                                         textInset: RowTextColumn.textInset)
                titleRow
            }
            // Done says what it counts in its own line instead (ADEV-131).
            if column.kind != .done && !column.description.isEmpty {
                Text(column.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.leading, RowTextColumn.textInset)
            }
        }
        .padding(.trailing, AstridTokens.Layout.Comfortable.boardColumnHeaderPaddingX)
        .padding(.top, AstridTokens.Layout.Comfortable.boardColumnHeaderPaddingTop)
        .padding(.bottom, AstridTokens.Layout.Comfortable.boardColumnHeaderPaddingBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        // No own background — the header sits directly on the column
        // frame, so it's the same surface as the side borders/footer.
    }

    @ViewBuilder
    private var titleRow: some View {
        HStack {
            Text(column.name)
                .font(.headline)
                .accessibilityIdentifier("board.column.\(column.id)")
            if column.kind == .done {
                // "Done … 15 ✓ This week", on the right where every other column's count
                // sits; a tap picks how far back (ADEV-131, ADEV-134).
                Spacer()
                DoneSinceMenu(since: $doneSince, count: BoardColumnSections.cardCount(displayedTasks)) { text in
                    BoardHeaderBadge {
                        HStack(spacing: Theme.spacing4) {
                            Text(verbatim: text)
                            Image(systemName: "chevron.down").imageScale(.small)
                        }
                    }
                }
                // The capsule IS the button. The system's own menu-button chrome drew a
                // second pill inside it (ADEV-134).
                .buttonStyle(.plain)
            } else {
                Spacer()
                countBadge
            }
        }
    }
}

/// Where a board card is on screen, for the details panel that opens beside it (AITD-679). A tap
/// tells the split layout's reporter where the card was, which decides the panel's side; while
/// the card is the panel's task it keeps reporting its frame, so the arrow follows it as the
/// column scrolls. No reporter (iPhone) and only the tap matters.
private struct BoardCardCalloutAnchor: ViewModifier {
    let taskId: String
    let isSelected: Bool
    let touch: TouchSelectionScope?
    let onTap: () -> Void
    @Environment(\.selectedRowReporter) private var reporter
    @State private var frame: CGRect = .zero
    /// This card view. A task moving column is drawn by a new view in its new column, which
    /// reports before this one disappears; naming the view keeps that disappearance from erasing
    /// where the card went (ADEV-175).
    @State private var source = UUID().uuidString

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { newFrame in
                frame = newFrame
                if isSelected { reporter?.reportCard(taskId: taskId, frame: newFrame, source: source) }
            }
            .onChange(of: isSelected) { _, selected in
                if selected { reporter?.reportCard(taskId: taskId, frame: frame, source: source) }
            }
            .onDisappear { reporter?.clear(taskId: taskId, source: source) }
            .touchSelectable(taskId, in: touch) {
                reporter?.openCard(taskId: taskId, frame: frame, source: source)
                onTap()
            }
    }
}
