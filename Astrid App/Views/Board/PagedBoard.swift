import SwiftUI

/// The one paged board scroller (ADEV-874). A list's board (`ProjectStatusBoardView`) and a
/// project's board (`ProjectTasksView`) both draw their columns through it, so they scroll the same
/// way. The project view once had its own copy, and that copy had lost five things:
/// - the haptic when a column snaps into place
/// - opening on Inbox
/// - the scroll to the open task's column, and following a card that changes column
/// - the trailing room beside the iPad panel
/// - the edge auto-advance while a card is dragged
///
/// The `one-paged-board` source contract keeps every paged board on this view.
///
/// One full-screen column per page on a phone, several side by side on a wide iPad
/// (`boardColumnsVisible`). The caller draws each column and gets the drag reporter to hand to
/// its `BoardColumnView`.
struct PagedBoard<Column: View>: View {
    let columns: [ProjectBoardColumn]
    /// The task open in the side panel, if any: the board scrolls to its column.
    var selectedTaskId: String?
    /// Which column holds a task, by the caller's own arrangement.
    let columnOf: (String) -> String?
    /// A left-to-right swipe at the first column opens the sidebar (ADEV-872); nil is inert.
    var onOpenSidebar: (() -> Void)?
    /// Space between the header chrome and the first row.
    var topInset: CGFloat = Theme.spacing8
    @ViewBuilder let column: (_ column: ProjectBoardColumn, _ onDragMoved: @escaping (CGPoint?) -> Void) -> Column

    /// Which card a tap opened the panel from: that card is already beside its panel, so the
    /// board does not scroll it anywhere (AITD-679).
    @Environment(\.selectedRowReporter) private var selectedRowReporter
    /// The currently snapped column, for the haptic on change.
    @State private var visibleColumnId: String?
    /// Whether the board still belongs on its opening column (ADEV-212, ADEV-1593).
    @State private var opening = BoardOpening()

    // MARK: Edge auto-advance while dragging a card (task 233ec244)

    /// The edge zone a dragged card is currently sitting in, if any.
    @State private var autoAdvanceEdge: BoardAutoAdvanceEdge?
    /// Which column last reported the drag point. Columns hand off as the board scrolls under the
    /// finger, and the incoming column can report before the outgoing one reports its exit, so a
    /// "drag left" only counts from the column that currently owns the drag.
    @State private var dragReporterColumnId: String?
    @State private var autoAdvanceTask: _Concurrency.Task<Void, Never>?
    /// Global x where the current drag was first seen: the baseline for "meaningful movement".
    @State private var dragOriginX: CGFloat?
    /// Whether this stay in the current edge zone has already moved the board. One advance per
    /// entry; the drag must leave and re-enter for another.
    @State private var hasAdvancedForThisEntry = false

    /// The open task and the column its card is in (ADEV-175).
    private var selectedSpot: BoardCardCallout.Spot? {
        guard let selectedTaskId, let columnId = columnOf(selectedTaskId) else { return nil }
        return .init(taskId: selectedTaskId, columnId: columnId)
    }

    var body: some View {
        GeometryReader { geo in
            let columnsVisible = boardColumnsVisible(availableWidth: geo.size.width)
            let columnWidth = geo.size.width / CGFloat(columnsVisible)
            let multiColumn = columnsVisible > 1

            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(columns) { boardColumn in
                        column(boardColumn) { globalPoint in
                            handleDragMoved(globalPoint, from: boardColumn.id,
                                            boardFrame: geo.frame(in: .global), proxy: proxy)
                        }
                        // Match the floating header's horizontal padding so the column lines up
                        // under the header chrome; side by side it makes a uniform gutter.
                        .padding(.horizontal, AstridTokens.Layout.Comfortable.boardColumnGap / 2)
                        .frame(width: columnWidth)
                        .id(boardColumn.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, topInset)
            }
            // Phone: full-page paging. iPad multi-column: each column's leading edge, so a swipe
            // reveals one more column at a time.
            .modifier(BoardScrollSnapModifier(multiColumn: multiColumn))
            .scrollPosition(id: $visibleColumnId)
            // With a task open the panel covers the board's trailing edge: trailing room lets any
            // column, the last included, scroll fully into view beside it.
            .contentMargins(.trailing,
                            selectedTaskId != nil ? max(0, geo.size.width - columnWidth) : 0,
                            for: .scrollContent)
            // Collapse that room at once on close; animated with the panel slide, the board
            // would re-snap and jump.
            .animation(nil, value: selectedTaskId)
            // Open on Inbox once the columns are there (ADEV-128, ADEV-212). Imperative, because
            // the binding no-ops when it already holds that id. Again at each new width, an iPad's
            // first layout not being its last; a board that was moved keeps its column (ADEV-1593).
            .onChange(of: OpeningInput(columnIds: columns.map(\.id), width: geo.size.width), initial: true) { _, _ in
                guard let id = opening.columnToShow(columns: columns, multiColumn: multiColumn,
                                                    width: geo.size.width, visible: visibleColumnId) else { return }
                visibleColumnId = id
                proxy.scrollTo(id, anchor: .leading)
            }
            .onBoardTouched { opening.moved() }
            // A drag interrupted by navigation must not scroll a board nobody is looking at.
            .onDisappear { endDrag() }
            .onChange(of: visibleColumnId) { _, newId in
                // A light tap as a column snaps into place, as the sidebar does on open and close.
                guard newId != nil else { return }
                Haptics.impact(.light)
            }
            // A task opened in the side panel: scroll to its column so its context shows.
            .onChange(of: selectedTaskId) { _, newId in
                guard let newId, let columnId = columnOf(newId) else { return }
                opening.moved()
                // A tapped card is already on screen, with the panel opened away from it.
                if selectedRowReporter?.openedCard?.taskId == newId { return }
                // Every time: the binding no-ops when the column is unchanged.
                withAnimation(ReducedMotion.standardSpring()) {
                    proxy.scrollTo(columnId, anchor: .leading)
                }
            }
            // The open card moved column: bring that column into view on the side it was opened
            // on, then dock the panel beside it once it holds still (ADEV-175, ADEV-848).
            .onChange(of: selectedSpot) { old, new in
                guard let moved = BoardCardCallout.moved(from: old, to: new) else { return }
                let edge = BoardCardCallout.scrollEdge(openedCard: selectedRowReporter?.openedCard?.frame,
                                                       board: geo.frame(in: .global))
                let reporter = selectedRowReporter
                withAnimation(ReducedMotion.standardSpring(), completionCriteria: .logicallyComplete) {
                    proxy.scrollTo(moved.columnId, anchor: edge == .leading ? .leading : .trailing)
                } completion: {
                    _Concurrency.Task { @MainActor in
                        await reporter?.reanchorOpenedCardOnceStill(taskId: moved.taskId)
                    }
                }
            }
            .boardSidebarSwipe(atFirstColumn: boardIsAtFirstColumn(visible: visibleColumnId,
                                                                   firstColumnId: columns.first?.id),
                               onOpenSidebar: onOpenSidebar)
            } // ScrollViewReader
        }
    }

    // MARK: - Edge auto-advance (tasks 233ec244, 84595f3c)

    /// A dragged card reported a new position, or left the board (nil). On a phone the column
    /// you want is almost never on screen when you pick a card up, and the drag owns the gesture,
    /// so a deliberate sideways drag moves the board one column instead.
    private func handleDragMoved(_ globalPoint: CGPoint?, from columnId: String,
                                 boardFrame: CGRect, proxy: ScrollViewProxy) {
        guard let globalPoint else {
            if dragReporterColumnId == columnId { endDrag() }
            return
        }
        dragReporterColumnId = columnId

        let originX = dragOriginX ?? globalPoint.x
        if dragOriginX == nil { dragOriginX = originX }

        let edge = boardAutoAdvanceEdge(dragX: globalPoint.x - boardFrame.minX,
                                        containerWidth: boardFrame.width)

        // Leaving the zone re-arms it: one advance per entry (task 84595f3c).
        if edge != autoAdvanceEdge {
            autoAdvanceEdge = edge
            hasAdvancedForThisEntry = false
            autoAdvanceTask?.cancel()
            autoAdvanceTask = nil
        }

        guard boardShouldAutoAdvance(edge: edge,
                                     travelSincePickup: globalPoint.x - originX,
                                     hasFiredForThisEntry: hasAdvancedForThisEntry),
              let edge,
              autoAdvanceTask == nil
        else { return }

        // Dwell debounces this one advance; it is not a repeat interval.
        autoAdvanceTask = _Concurrency.Task { @MainActor in
            try? await _Concurrency.Task.sleep(
                nanoseconds: UInt64(boardAutoAdvanceDwell * 1_000_000_000))
            guard !_Concurrency.Task.isCancelled else { return }

            let snapshot = columns
            guard let currentIndex = snapshot.firstIndex(where: { $0.id == visibleColumnId }),
                  let targetIndex = boardAutoAdvanceTarget(currentIndex: currentIndex,
                                                           edge: edge,
                                                           columnCount: snapshot.count)
            else { return }  // the end of the board: stop, don't wrap

            hasAdvancedForThisEntry = true
            opening.moved()
            withAnimation(ReducedMotion.standardSpring()) {
                proxy.scrollTo(snapshot[targetIndex].id, anchor: .leading)
            }
            // Keep the snap binding in step; its onChange supplies the haptic.
            visibleColumnId = snapshot[targetIndex].id
        }
    }

    /// The drag ended: clear everything so the next pickup starts from a clean baseline.
    private func endDrag() {
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        autoAdvanceEdge = nil
        dragReporterColumnId = nil
        dragOriginX = nil
        hasAdvancedForThisEntry = false
    }
}

/// What the opening column depends on: a change of either asks for it again.
private struct OpeningInput: Equatable {
    let columnIds: [String]
    let width: CGFloat
}

private extension View {
    /// Runs when a finger takes hold of the board's scroll, never for a scroll the app makes.
    @ViewBuilder
    func onBoardTouched(_ action: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { action() }
            }
        } else {
            // macOS 14, the Mac's floor, which compiles this view and has its own board scroller.
            self
        }
    }
}
