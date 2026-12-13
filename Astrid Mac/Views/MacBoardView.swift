//  MacBoardView.swift
//  Astrid for Mac — project-status board (Task 196d482a). Columns and cards are astrid-core's
//  `board`, through the shared `BoardModel` (AITD-461): the board iOS draws — top-level cards in
//  the list's manual order, Done holding recent work. Cards drag between columns via
//  Transferable and move through the core's `moveTaskToColumn`.

#if os(macOS)
import AstridCore
import SwiftUI

struct MacBoardView: View {
    let listId: String
    /// The task whose details pop-out is open, for the card's selection outline.
    var selectedTaskId: String?
    /// Every selected card (ADEV-749): Shift extends within a column, ⌘ toggles across the board.
    /// Empty from a caller that keeps one open card only (a project's board row).
    var selectedTaskIds: Set<String> = []
    /// The anchor and focus beside `selectedTaskIds`, for the next Shift click (ADEV-706).
    var selectionEnds = TaskSelection()
    /// Shift/⌘ changed the selection, or a bulk action ended it. Nil: the board keeps one card.
    var onSelectionChange: ((TaskSelection) -> Void)? = nil
    /// A card was clicked: open its details the way a list row does — the pop-out, docked on the
    /// side of the card with more room (AITD-679). The frame is the card's, in the global space;
    /// nil when there is no card to stand beside (a card just added).
    var onOpenCard: (String, CGRect?) -> Void = { _, _ in }
    /// The open card changing column (ADEV-175, ADEV-833). `openedCardFrame` is where it was when
    /// clicked, for which edge its new column scrolls to (nil: the leading edge). `willMove` closes
    /// the pop-out as the card leaves; `moved` docks it beside the card and opens it again once
    /// the board and the column have scrolled the card into view.
    var cardMove = MacBoardCardMove()
    /// Draw this list as its row of a project's board: the project's columns, the list's cards
    /// (core `projectBoardRow`, D67). Nil is the list's own board (ADEV-59).
    var rowOfProjectId: String? = nil
    /// A fixed height for the columns — a project board's row shows three or four cards and
    /// scrolls inside each column. Nil fills the window, as the list's own board does (ADEV-59).
    var columnHeight: CGFloat? = nil
    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    @StateObject private var taskService = TaskService.shared
    @StateObject private var listService = ListService.shared
    /// The columns and their cards, as astrid-core draws them — iOS's board (AITD-461).
    @StateObject private var board = BoardModel()
    @StateObject private var appModel = MacAppModel.shared
    @State private var dropTargetColumnId: String?
    @StateObject private var memberService = ListMemberService.shared
    /// The cached hi-fi empathy frame for an empty column (ADEV-127).
    @ObservedObject private var empathyArt = EmpathyArtService.shared

    /// The board's own width, measured — the columns divide it (AITD-330).
    @State private var boardWidth: CGFloat = 0
    /// The board's frame in the global space — which half the open card was in (ADEV-175).
    @State private var boardFrame: CGRect = .zero
    /// The moved card, once the board has scrolled its new column into view: that column then
    /// scrolls the card into view, and only after both does the pop-out open again (ADEV-833).
    /// The two scrolls used to run at once, and the pop-out docked at a mid-scroll frame.
    @State private var settlingSpot: BoardCardCallout.Spot?

    /// The open task and the column its card is in (ADEV-175).
    private var selectedSpot: BoardCardCallout.Spot? {
        guard let selectedTaskId, let columnId = board.columnId(of: selectedTaskId) else { return nil }
        return .init(taskId: selectedTaskId, columnId: columnId)
    }

    /// What each column gets: an equal share of the room, never below the floor.
    private var columnWidth: CGFloat {
        MacLayout.boardColumnWidth(columnCount: columns.count, availableWidth: boardWidth)
    }

    private var list: TaskList? { listService.lists.first { $0.id == listId } }

    /// The board draws no header of its own (AITD-553: "this separate header needs to go!").
    /// Its only control was a ⋯ holding Disable Board; that is in List Settings ▸ Admin now, and
    /// the window toolbar is the one header — the board is only ever shown when it is enabled
    /// (`MacViewMode.offersBoard`), so its Enable branch never drew.
    static let hasHeaderStrip = false

    /// The board shows several columns, so it snaps by column like iPad's multi-column board (ADEV-315).
    static let scrollSnap = BoardScrollSnap(multiColumn: true)

    private var columns: [ProjectBoardColumn] { board.columns.map(\.column) }

    /// A column's panel, tinted while a card is dragged over it. Shared with the project's flat
    /// board (ADEV-788), so the two boards cannot drift.
    static func columnBackground(isDropTarget: Bool) -> some View {
        RoundedRectangle(cornerRadius: AstridTokens.Layout.Compact.boardColumnRadius)
            .fill(isDropTarget ? Theme.accent.opacity(0.15) : Theme.bgTertiary.opacity(0.4))
    }

    /// What the cards draw as selected: the whole selection, or the one open card.
    private var selection: Set<String> {
        selectedTaskIds.union(selectedTaskId.map { [$0] } ?? [])
    }

    /// How far back Done goes on this list's board, per person (ADEV-131).
    @State private var doneSince: DoneSince = .default

    /// The period Done's header names is part of the question, so Done holds every card finished
    /// since it rather than the list's window (ADEV-140).
    private var query: BoardModel.Query {
        BoardModel.Query(listId: listId, rowOfProjectId: rowOfProjectId, doneSince: doneSince.wireValue())
    }

    /// Each column's cards, from the core's ids: the service's own tasks.
    private func cardsByColumn() -> [String: [Task]] {
        Dictionary(board.columns.map { col -> (String, [Task]) in
            let cards = BoardModel.cards(col, in: taskService.tasksById)
            return (col.id, col.kind == .done ? doneSince.filter(cards) : cards)
        }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: MacLayout.boardColumnSpacing) {
                    let buckets = cardsByColumn()
                    // Every card in board order: what ⌘ reaches and a bulk action is ordered by (ADEV-749).
                    let boardIds = columns.flatMap { (buckets[$0.id] ?? []).map(\.id) }
                    ForEach(columns) { col in
                        columnView(col, items: buckets[col.id] ?? [], boardIds: boardIds).id(col.id)
                    }
                }
                // A sideways wheel push, swipe or arrow key pages the board a screenful of
                // columns and stops on a column edge, as the web board does (ADEV-315, ADEV-585).
                // It sits inside the scroll view so it can drive it.
                .background(MacBoardPaging(stride: columnWidth + MacLayout.boardColumnSpacing,
                                           columnCount: columns.count, arrowsPage: selectedTaskId == nil))
                .scrollTargetLayout()
                .frame(height: columnHeight)
                .padding(.vertical, MacLayout.boardPadding)
            }
            // The side gutter is a content margin, not padding inside the columns' stack: the
            // pager rests a column on the margin, so the gutter survives it.
            .contentMargins(.horizontal, MacLayout.boardPadding, for: .scrollContent)
            // The open card moved column — completed into Done, marked to-do out of it: scroll the
            // column it went to into view on the side it was opened on, clear of the pop-out, then
            // the column scrolls the card into view (ADEV-175). The pop-out closes for the move and
            // opens again beside the card once both scrolls are done (ADEV-833).
            .onChange(of: selectedSpot) { old, new in
                guard let moved = BoardCardCallout.moved(from: old, to: new) else { return }
                cardMove.willMove(moved)
                let edge = BoardCardCallout.scrollEdge(openedCard: cardMove.openedCardFrame, board: boardFrame)
                withAnimation(MacMotion.medium, completionCriteria: .logicallyComplete) {
                    proxy.scrollTo(moved.columnId, anchor: edge == .leading ? .leading : .trailing)
                } completion: {
                    settlingSpot = moved
                }
            }
            } // ScrollViewReader
            // The columns share whatever room the board has, down to their minimum — below that
            // this still scrolls, exactly as it did when the width was fixed (AITD-330).
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boardWidth = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { boardFrame = $0 }
            .macScrollBars(showScrollBars)
            .scrollContentBackground(.hidden)
        }
        .background(Theme.bgPrimary)   // pervasive theme background (Ocean cyan) behind the board
        // The card's leading control offers an assignee picker (task 9be8cb1b), and it can only
        // list people it knows about. Fetching here rather than relying on another screen having
        // opened the members sheet first, which is not something the board can assume.
        .task(id: listId) { try? await memberService.fetchMembers(listId: listId) }
        .task(id: query) { board.update(query) }
        .task(id: listId) { doneSince = DoneSince.load(listId: listId, userId: AuthManager.shared.userId) }
        .onChange(of: doneSince) { _, since in since.save(listId: listId, userId: AuthManager.shared.userId) }
    }

    private func columnView(_ col: ProjectBoardColumn, items: [Task], boardIds: [String]) -> some View {
        let columnIds = items.map(\.id)
        return VStack(alignment: .leading, spacing: AstridTokens.Layout.Compact.boardColumnHeaderPaddingBottom) {
            // iOS's header (ADEV-483, ADEV-490): the state's symbol centred over the cards'
            // controls, the title at the cards' text column. No stack spacing: the symbol's own
            // padding is the gap.
            HStack(alignment: .center, spacing: .zero) {
                BoardColumnHeaderLeading(column: col,
                                         size: BoardColumnGeometry.Compact.symbolSize,
                                         padding: BoardColumnGeometry.Compact.headerSymbolPadding,
                                         textInset: BoardColumnGeometry.Compact.textInset)
                HStack {
                    Text(col.name).macFont(.headline).foregroundStyle(Theme.textSecondary)
                    if col.kind == .done {
                        // "Done … 15 ✓ This week", on the right — a click picks how far back
                        // (ADEV-131, ADEV-134).
                        Spacer()
                        // iOS's capsule (ADEV-166): the shared header badge IS the button.
                        DoneSinceMenu(since: $doneSince, count: items.count) { text in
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
                        Spacer()
                        BoardHeaderBadge { Text(verbatim: "\(items.count)") }
                    }
                }
            }
            .help(col.description)
            // The CARDS scroll, not the board. Without this the column was a plain stack of
            // every card, so a long column simply grew past the bottom of the window and took
            // the whole board with it — the header and the add-card field went with it and
            // there was no way to reach them (task e508ae5b).
            //
            // Lazy, because a column is exactly the place a list gets long.
            ScrollViewReader { cardsProxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: AstridTokens.Layout.Compact.boardCardGap) {
                    ForEach(items) { t in card(t, in: col, columnIds: columnIds, boardIds: boardIds).id(t.id) }
                }
                // An empty column says something about its own state, as on iOS (ADEV-81).
                if items.isEmpty {
                    // The shared empty state at the Mac's density, as on iOS (ADEV-166). The hi-fi
                    // art, once today's set is cached; a project's short rows skip it so one board
                    // never shows a different metaphor per row (ADEV-127).
                    // The frame, and over it its moving marker when it has one (ADEV-604).
                    let art = rowOfProjectId == nil ? empathyArt.art(listId: listId, column: col) : nil
                    AstridSpeechBubble(
                        message: BoardColumnEmptyMessage.decide(col).text,
                        character: art?.image,
                        density: rowOfProjectId == nil ? .compact : .textOnly,
                        marker: art?.marker,
                        messageIdentifier: "board.column.empty.\(col.id)")
                        .padding(.leading, rowOfProjectId == nil ? Theme.spacing16 : 0)
                        .padding(.vertical, Theme.spacing8)
                }
            }
            .macScrollBars(showScrollBars)
            .scrollContentBackground(.hidden)
            // The open card arriving in this column scrolls into view once the board has scrolled
            // to the column, so the pop-out has a card to open beside (ADEV-175, ADEV-833).
            .onChange(of: settlingSpot) { _, spot in
                guard let spot, spot.columnId == col.id else { return }
                withAnimation(MacMotion.medium, completionCriteria: .logicallyComplete) {
                    cardsProxy.scrollTo(spot.taskId, anchor: .center)
                } completion: {
                    settlingSpot = nil
                    cardMove.moved(spot.taskId)
                }
            }
            } // ScrollViewReader
            // Takes the room left over between the header and the add field, so those two
            // stay put at the top and bottom of the column instead of scrolling away.
            .frame(maxHeight: .infinity)
            // Stays at the bottom of the column (iPad/web placement). Not on Done, as on iOS
            // (`BoardColumnView.shouldShowFooter`): a card is not born finished (ADEV-60).
            if MacProjectViewPlan.columnAdds(col) { addCardField(col) }
        }
        .padding(AstridTokens.Layout.Compact.boardColumnBodyPaddingX)
        .frame(width: columnWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Self.columnBackground(isDropTarget: dropTargetColumnId == col.id))
        .animation(MacMotion.fast, value: dropTargetColumnId)   // drop-target highlight eases (4c7b9f08)
        .dropDestination(for: String.self) { items, _ in
            // A list dragged from the sidebar is not a card (web `PROJECT_BOARD_LIST_DRAG_TYPE`).
            guard let taskId = items.first, ProjectBoardListDrag.listId(from: taskId) == nil else { return false }
            // Dragging one card of a multi-selection moves all of it (ADEV-749).
            let targets = MacBoardSelection.targets(of: taskId, selection: selection, board: boardIds)
            if targets.count > 1 { move(taskIds: targets, to: col) } else { move(taskId: taskId, to: col) }
            return true
        } isTargeted: { dropTargetColumnId = $0 ? col.id : nil }
    }

    /// The column's Add-a-task bar: the SAME bar the list column draws (AITD-431), told which
    /// column it is in so the card is born there. It was a bare TextField of its own, without the
    /// list's defaults, smart parsing, the defaults picker or ⊕.
    @ViewBuilder private func addCardField(_ col: ProjectBoardColumn) -> some View {
        MacQuickAddBar(selectedListId: listId, selectionIsVirtual: false, list: list,
                       column: col, style: .boardColumn,
                       // ⊕ adds the card and opens its details, as the list's ⊕ does.
                       onOpen: { created in onOpenCard(created.id, nil) })
    }

    /// The board's card (`MacBoardCard`), the one a project's flat board draws too (ADEV-876).
    private func card(_ t: Task, in col: ProjectBoardColumn, columnIds: [String],
                      boardIds: [String]) -> some View {
        let targets = MacBoardSelection.targets(of: t.id, selection: selection, board: boardIds)
        return MacBoardCard(
            task: t, column: col, listId: listId, members: members,
            isSelected: MacBoardSelection.isSelected(t.id, selection: selection),
            isOpen: selectedTaskId == t.id,
            selectionActions: targets.count > 1 ? { selectionActions($0, targets) } : nil,
            onOpen: onOpenCard,
            onClick: { frame in
                // Shift+click extends within this column and ⌘-click toggles across the board, through
                // the core's selection rule, as a list row does (ADEV-749).
                let flags = NSEvent.modifierFlags
                guard let onSelectionChange else { return onOpenCard(t.id, frame) }
                switch MacBoardSelection.click(current: selection, ends: selectionEnds, tapped: t.id,
                                               shift: flags.contains(.shift), command: flags.contains(.command),
                                               column: columnIds, board: boardIds) {
                case .open: onOpenCard(t.id, frame)
                case .select(let next): onSelectionChange(next)
                }
            })
    }

    // MARK: moves

    private func move(taskId: String, to col: ProjectBoardColumn) {
        // The core's move against this board's columns (CONTRACTS D45): nothing when the card is
        // already there, un-complete before leaving Done, Done through the completion service.
        // Into Waiting, the core may ask what the task waits for (AITD-631): the prompt moves it
        // again with the answer, and Cancel leaves it where it was.
        guard let task = taskService.tasksById[taskId] else { return }
        let listId = self.listId
        AppActions.perform("Move task") {
            try await WaitingPromptPresenter.shared.move(task) { wait in
                try await TaskService.shared.moveToBoardColumn(taskId: taskId, columnId: col.id,
                                                               listId: listId, wait: wait)
            }
        }
    }

    /// Several selected cards dropped on a column (ADEV-749): the core's plan says which it reaches
    /// (`moveToColumn`), the banner names what it skipped, and each moves as a single drop would.
    private func move(taskIds: [String], to col: ProjectBoardColumn) {
        let tasks = taskIds.compactMap { taskService.tasksById[$0] }
        let listId = self.listId
        for t in MacAppModel.reachable(tasks, MacBoardSelection.moveAction(columnId: col.id)) {
            AppActions.perform("Move task") {
                try await TaskService.shared.moveToBoardColumn(taskId: t.id, columnId: col.id, listId: listId)
            }
        }
    }

    /// The card menu on a card inside a multi-selection acts on all of it (ADEV-749) — the same
    /// selection actions a list row's menu uses (ADEV-706), skips and banner included.
    private func selectionActions(_ single: MacTaskRowMenuActions, _ ids: [String]) -> MacTaskRowMenuActions {
        let tasks = { ids.compactMap { taskService.tasksById[$0] } }
        var actions = single
        actions.toggleComplete = {
            MacAppModel.complete(tasks())
            onSelectionChange?(TaskSelection())
        }
        actions.setPriority = { MacAppModel.setPriority($0.rawValue, on: tasks()) }
        actions.move = { target in for task in MacAppModel.reachable(tasks(), .addToList) { MacBoardCard.moveToList(task, target) } }
        actions.delete = { if MacAppModel.delete(tasks()) { onSelectionChange?(TaskSelection()) } }
        return actions
    }

    /// Members of the list this board belongs to, for the assignee picker. Empty until the fetch
    /// lands, and an empty picker is honest about that — it offers only Unassigned rather than
    /// pretending nobody exists.
    private var members: [ListMember] { memberService.membersByList[listId] ?? [] }
}

/// A board card (ADEV-876): what the list's board draws, and what a project's flat board draws, so
/// the two cannot look or behave differently. The project board drew a list row on its cards, which
/// is a card of its own inside the column's card, without the leading control, hover or menu.
struct MacBoardCard: View {
    let task: Task
    let column: ProjectBoardColumn
    /// The board's list: the menu's current list and where full screen opens it.
    let listId: String
    /// The list's members, for the leading control's assignee picker.
    let members: [ListMember]
    /// Draws the selection outline.
    let isSelected: Bool
    /// The card whose details are open: it reports its frame for the pop-out's arrow.
    let isOpen: Bool
    /// In a multi-selection the menu acts on all of it (ADEV-749); nil acts on this card.
    var selectionActions: ((MacTaskRowMenuActions) -> MacTaskRowMenuActions)? = nil
    /// Open a task's details beside its card (rename opens them, AITD-471).
    let onOpen: (String, CGRect?) -> Void
    /// A click anywhere but the leading control, with the card's global frame.
    let onClick: (CGRect?) -> Void

    @StateObject private var taskService = TaskService.shared
    @StateObject private var listService = ListService.shared
    @State private var hovering = false
    /// Shared with the detail panel and its header toggle, so "full screen" means one
    /// thing app-wide (7017c3c1).
    @AppStorage("macDetailFullScreen") private var detailFullScreen = false
    /// For the card menu's "Open in new window" — the same action the list row offers (AITD-372).
    @Environment(\.openWindow) private var openWindow
    /// Priority being picked on a card, before the save lands (task 9be8cb1b).
    ///
    /// `MacPriorityPicker` WRITES its binding as well as calling `onSelect`, so a read-only
    /// binding would leave the swatch showing the old value for the instant the popover is still
    /// up. Cleared on save, after which the task itself is the truth again.
    @State private var priorityDraft: Task.Priority?
    /// The last priority this card WROTE, as opposed to the one it was rendered with. Only a
    /// repeat of this is worth suppressing.
    @State private var lastWrittenPriority: Task.Priority?

    /// The cached task, not a chip-carrying copy (a project's view): writes go through the one door.
    private var t: Task { taskService.tasksById[task.id] ?? task }

    var body: some View {
        let t = self.t
        return HStack(alignment: .top, spacing: BoardColumnGeometry.Compact.gap) {
            // The SAME control the detail panel uses (task 9be8cb1b). This was a button whose
            // only action was complete, which made the most prominent thing on a card a
            // trapdoor: the click that reads as "pick this one" finished the task.
            //
            // The control already depicts priority (its colour) and assignee (whose photo),
            // so those are what it should let you set — the argument `MacLeadingControlButton`
            // was written for. Adopting it rather than copying it is the point: a second
            // implementation is exactly how the board and the panel came to disagree.
            VStack(spacing: 0) {
                MacLeadingControlButton(
                    task: t,
                    priority: priorityBinding,
                    members: members,
                    surface: .boardCard,
                    onPriority: { setPriority($0) },
                    onAssignee: { setAssignee($0) },
                    onToggleComplete: { toggleComplete() }
                )
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).foregroundStyle(Theme.textPrimary).strikethrough(t.completed)
                // The task id, muted, then the completed pill, a question's pill, the working and
                // escalation notes, then the date — the iOS card's metadata row (AITD-505, ADEV-550).
                // Every status note is on this row, never a line of its own (ADEV-743, ADEV-744).
                let meta = BoardCardMeta.items(for: t, viewerId: AuthManager.shared.userId)
                if !meta.isEmpty {
                    // Wraps when the items don't fit; one wider than the card truncates (ADEV-690).
                    FlowLayout(spacing: 6, rowSpacing: Theme.spacing2) {
                        ForEach(Array(meta.enumerated()), id: \.offset) { _, item in
                            switch item {
                            case .identifier(let identifier):
                                Text(identifier).lineLimit(1)
                                    .accessibilityIdentifier("board.card.taskId")
                            case .completedOn(let completedOn):
                                // "✓ on Dec 9" (Jon, 2026-11-19). A finished card is only ever in Done.
                                CompletedOnPill(text: completedOn)
                            case .question:
                                BoardQuestionBadge(task: t)
                            case .working(let working):
                                // "In progress · 14m" or "Waiting to land" (ADEV-723), a solid pill (ADEV-753).
                                AstridPill(text: working.text, style: BoardWorkingLine.style)
                                    .accessibilityIdentifier("board.card.working")
                            case .attention(let attention):
                                // Why the server escalated the card (`TaskAttention`).
                                Text(attention).lineLimit(2).foregroundStyle(Theme.warningInk)
                            case .due:
                                // The row's short format, not `style: .date` ("October 3, 2027") (AITD-520).
                                if let due = MacDueText.text(for: t.dueDateTime, isAllDay: t.isAllDay) {
                                    Text(due).lineLimit(1)
                                }
                            }
                        }
                    }
                    .macFont(.caption2).foregroundStyle(Theme.textMuted)
                }
                // The Pending results column draws each card's experiment results (ADEV-323).
                if column.id == GoalSignalsWording.resultsColumnRole {
                    MacPendingResultsCardLines(taskId: t.id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(BoardColumnGeometry.Compact.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacSelectionStyle.fill(isSelected: false, hovering: hovering))
        .clipShape(RoundedRectangle(cornerRadius: AstridTokens.Layout.Compact.boardCardRadius))
        // The selection outline the pop-out wears too (b8d1ec16, AITD-302), hover-hairline otherwise.
        .overlay(RoundedRectangle(cornerRadius: AstridTokens.Layout.Compact.boardCardRadius)
            .stroke(MacSelectionStyle.borderColor(isSelected: isSelected, hovering: hovering),
                    lineWidth: MacSelectionStyle.borderWidth(isSelected: isSelected)))
        // The card as one element that says whether it is selected — VoiceOver, and the UI test
        // that Shift/⌘-clicks cards (ADEV-749).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board.card.\(t.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // A click anywhere but the leading control opens the details the way a list row does —
        // the pop-out beside the card — never inline in the column (AITD-679). The control
        // takes its own clicks first.
        // The pop-out frame is reported only for the one open card.
        .modifier(MacBoardCardAnchor(isSelected: isOpen, onOpen: onClick))
        .onHover { h in withAnimation(ReducedMotion.hover) { hovering = h } }
        // Right-click gets the SAME actions as a list row (AITD-372). Rendered from the shared
        // model rather than restated here, so the board cannot fall behind the row: a card had no
        // context menu at all while the row had nine actions.
        //
        // Before `.draggable`, so the menu wins the right-click. A card is a drag source, and a
        // drag gesture attached first swallows the secondary click on the way past.
        .contextMenu {
            MacTaskRowMenuContent(
                task: t,
                surface: .boardCard,
                lists: listService.lists,
                currentListId: listId,
                actions: selectionActions?(cardActions) ?? cardActions
            )
        }
        .draggable(t.id)
    }

    /// One set of card actions for both the right-click menu and the open card's ⋮ (AITD-470).
    private var cardActions: MacTaskRowMenuActions {
        let t = self.t
        return MacTaskRowMenuActions(
            toggleComplete: { toggleComplete() },
            // Opens the details, whose title is a field (AITD-471, AITD-679).
            rename: { if !isOpen { onOpen(t.id, nil) } },
            setPriority: { setPriority($0) },
            move: { Self.moveToList(t, $0) },
            copyToList: { target in
                AppActions.perform("Copy task") {
                    _ = try await TaskService.shared.copyTask(id: t.id, targetListId: target, includeComments: true)
                }
            },
            share: {
                AppActions.perform("Share task") {
                    if let url = try await MacTaskActions.makeShareURL(taskId: t.id) {
                        MacTaskActions.presentShareSheet(url: url, relativeTo: nil)
                    }
                }
            },
            copyToPasteboard: {
                MacTaskActions.copyToPasteboard(
                    MacTaskActions.clipboardText(title: t.title, shareURL: nil))
            },
            openInNewWindow: { openWindow(id: "task", value: t.id) },
            delete: { deleteTask() },
            // Open this task filling the content area (AITD-377): set the app-wide full-screen flag
            // and select the task, so `MacDetailPresentation` renders the pane over the board.
            fullScreen: {
                withAnimation(MacMotion.fast) { detailFullScreen = true }
                MacAppModel.shared.openTask(listId: listId, taskId: t.id)
            }
        )
    }

    private func toggleComplete() {
        let t = self.t
        // Recorded for ⌘Z, as the list row has always done. A card that completes a task without
        // an undo step is the same click with less of a way back (AITD-372).
        MacUndoCoordinator.shared.record(MacUndo.completeStep(previous: [t.id: t.completed],
                                                             to: !t.completed))
        AppActions.perform("Complete task") {
            _ = try await TaskService.shared.completeTask(id: t.id, completed: !t.completed, task: t)
        }
    }

    // MARK: - The card menu's remaining actions (AITD-372)
    //
    // Each is the SAME service call the list row's menu makes, undo step included, so the two
    // menus cannot mean different things by the same word.

    /// Move to another LIST, as opposed to moving between the board's own columns.
    static func moveToList(_ t: Task, _ targetListId: String) {
        MacUndoCoordinator.shared.record(
            MacUndo.moveStep(previous: [t.id: t.listIds ?? []], to: targetListId))
        AppActions.perform("Move task") {
            _ = try await TaskService.shared.updateTask(taskId: t.id, listIds: [targetListId], task: t)
        }
    }

    private func deleteTask() {
        let t = self.t
        MacUndoCoordinator.shared.record(MacUndo.deleteStep(
            snapshots: MacUndoCoordinator.shared.deletionSnapshots(for: [t],
                                                                   allTasks: taskService.tasks)))
        AppActions.perform("Delete task") {
            try await TaskService.shared.deleteTask(id: t.id, task: t)
        }
    }

    // MARK: - The leading control's three actions (task 9be8cb1b)

    private var priorityBinding: Binding<Task.Priority> {
        let current = t.priority
        return Binding(get: { priorityDraft ?? current }, set: { priorityDraft = $0 })
    }

    private func setPriority(_ priority: Task.Priority) {
        let t = self.t
        // Asked of the shared rule, which does NOT consult `t.priority`. Comparing the tap
        // against the card's snapshot is what stalled this: whichever priority the card was
        // rendered with became a dead button, and the draft was wiped so it snapped back.
        let outcome = MacBoardPriorityTap.tap(priority, lastWritten: lastWrittenPriority)

        // The card shows what was pressed, always — even when there is nothing to write.
        priorityDraft = outcome.draft

        guard let write = outcome.write else { return }
        lastWrittenPriority = write
        AppActions.perform("Set priority") {
            _ = try await TaskService.shared.updateTask(taskId: t.id, priority: write.rawValue, task: t)
            // Only if this write is still the newest thing the user asked for: clearing
            // unconditionally discarded a tap made while this one was in flight.
            priorityDraft = MacBoardPriorityTap.draftAfterWriting(write, currentDraft: priorityDraft)
        }
    }

    private func setAssignee(_ assigneeId: String?) {
        let t = self.t
        AppActions.perform("Set assignee") {
            _ = try await TaskService.shared.updateTask(taskId: t.id, assigneeId: assigneeId ?? "", task: t)
        }
    }
}

/// Where a board card is on screen (AITD-679). A click hands its frame to the pop-out, which docks
/// on the side with more room; while it is the open card it keeps reporting the frame, so the
/// arrow follows it as the column scrolls. Shared by the list board and the project board.
struct MacBoardCardAnchor: ViewModifier {
    let isSelected: Bool
    let onOpen: (CGRect?) -> Void
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { onOpen(frame) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .background(GeometryReader { g in
                Color.clear.preference(key: MacSelectedCardFrameKey.self,
                                       value: isSelected ? g.frame(in: .global) : nil)
            })
    }
}

/// The open card reports its frame (global) so the pop-out's arrow points at it (AITD-679), as
/// the selected row reports its middle. First non-nil wins.
struct MacSelectedCardFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = value ?? nextValue()
    }
}
#endif
