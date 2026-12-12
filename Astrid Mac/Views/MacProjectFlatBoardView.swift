//  MacProjectFlatBoardView.swift
//  Astrid for Mac — a project's board in a sort other than List (ADEV-788; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`), as on iPhone and iPad (ADEV-751): one board on the project's
//  columns, every task in the project's lists once, in the chosen sort. The columns and their cards
//  are the core's `projectView` (`ProjectViewRule.View.columns`).
//
//  A project keeps no order of its own (spec rule 6): a card dropped on another column changes only
//  its status, through the task's own board (`TaskService.moveToBoardColumn`), and one dropped in
//  its own column writes nothing (`MacProjectViewPlan.drop`). Sorted by List the board is the lanes
//  (`MacProjectBoardView`), so this never sees sections.

#if os(macOS)
import SwiftUI

struct MacProjectFlatBoardView: View {
    let view: ProjectViewRule.View
    /// Done's window, kept per project as iOS does (`ProjectTasksView.doneSinceKey`).
    @Binding var doneSince: DoneSince
    var selectedTaskId: String?
    let onOpenTask: (String, CGRect?) -> Void
    let onToggle: (Task) -> Void
    /// The list a card typed under a column joins (`MacProjectViewPlan.newTaskList`); nil draws
    /// no field (a project with no lists).
    var newTaskList: TaskList? = nil

    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    @State private var boardWidth: CGFloat = 0
    @State private var dropTargetColumnId: String?

    private var columnWidth: CGFloat {
        MacLayout.boardColumnWidth(columnCount: view.columns.count, availableWidth: boardWidth)
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: MacLayout.boardColumnSpacing) {
                ForEach(view.columns) { column in columnView(column).id(column.id) }
            }
            .background(MacBoardPaging(stride: columnWidth + MacLayout.boardColumnSpacing,
                                       columnCount: view.columns.count, arrowsPage: selectedTaskId == nil))
            .scrollTargetLayout()
            .padding(.vertical, MacLayout.boardPadding)
        }
        .contentMargins(.horizontal, MacLayout.boardPadding, for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boardWidth = $0 }
        .macScrollBars(showScrollBars)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("projectView.board")
    }

    private func columnView(_ column: ProjectViewRule.BoardColumn) -> some View {
        let col = column.column
        let cards = col.kind == .done ? doneSince.filter(column.tasks) : column.tasks
        return VStack(alignment: .leading, spacing: AstridTokens.Layout.Compact.boardColumnHeaderPaddingBottom) {
            HStack(alignment: .center, spacing: .zero) {
                BoardColumnHeaderLeading(column: col,
                                         size: BoardColumnGeometry.Compact.symbolSize,
                                         padding: BoardColumnGeometry.Compact.headerSymbolPadding,
                                         textInset: BoardColumnGeometry.Compact.textInset)
                HStack {
                    Text(col.name).macFont(.headline).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if col.kind == .done {
                        DoneSinceMenu(since: $doneSince, count: cards.count) { text in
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
                        BoardHeaderBadge { Text(verbatim: "\(cards.count)") }
                    }
                }
            }
            .help(col.description)
            // The cards scroll inside the column, so the header stays put (task e508ae5b).
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: AstridTokens.Layout.Compact.boardCardGap) {
                    ForEach(cards) { task in card(task) }
                }
                if cards.isEmpty {
                    AstridSpeechBubble(message: BoardColumnEmptyMessage.decide(col).text, character: nil,
                                       density: .textOnly, marker: nil,
                                       messageIdentifier: "board.column.empty.\(col.id)")
                        .padding(.vertical, Theme.spacing8)
                }
            }
            .macScrollBars(showScrollBars)
            .scrollContentBackground(.hidden)
            .frame(maxHeight: .infinity)
            // Add a task at the column's foot, the list board's own field (ADEV-828).
            if let list = newTaskList, MacProjectViewPlan.columnAdds(col) {
                MacQuickAddBar(selectedListId: list.id, selectionIsVirtual: false, list: list,
                               column: col, style: .boardColumn,
                               onOpen: { created in onOpenTask(created.id, nil) })
            }
        }
        .padding(AstridTokens.Layout.Compact.boardColumnBodyPaddingX)
        .frame(width: columnWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(MacBoardView.columnBackground(isDropTarget: dropTargetColumnId == col.id))
        .animation(MacMotion.fast, value: dropTargetColumnId)
        .dropDestination(for: String.self) { payloads, _ in
            // A list dragged from the sidebar is not a card (web `PROJECT_BOARD_LIST_DRAG_TYPE`).
            guard let taskId = payloads.first, ProjectBoardListDrag.listId(from: taskId) == nil
            else { return false }
            return drop(taskId, onto: column)
        } isTargeted: { dropTargetColumnId = $0 ? col.id : nil }
        .accessibilityIdentifier("projectView.board.column.\(col.id)")
    }

    /// The row a list draws, on a card: the checkbox completes through the one door, a click opens
    /// the pop-out beside it, and the core's chips name the task's lists.
    private func card(_ task: Task) -> some View {
        MacProjectFlatBoardCard(task: task, isSelected: task.id == selectedTaskId,
                                onOpen: { onOpenTask(task.id, $0) }, onToggle: { onToggle(task) })
            .draggable(task.id)
    }

    /// What a drop writes (spec rule 6). Into Waiting the core may ask what the task waits for; the
    /// prompt moves it again with the answer.
    private func drop(_ taskId: String, onto column: ProjectViewRule.BoardColumn) -> Bool {
        guard let task = view.columns.flatMap(\.tasks).first(where: { $0.id == taskId })
                ?? TaskService.shared.tasksById[taskId] else { return false }
        guard case .status(let columnId) = MacProjectViewPlan.drop(task, onto: column, in: view)
        else { return false }
        let held = TaskService.shared.tasksById[taskId] ?? task
        AppActions.perform("Move task") {
            try await WaitingPromptPresenter.shared.move(held) { wait in
                try await TaskService.shared.moveToBoardColumn(taskId: taskId, columnId: columnId, wait: wait)
            }
        }
        return true
    }
}

/// One card on the flat board. It knows where it is on screen, as a list board's card does
/// (`MacBoardCardAnchor`, AITD-679): a click hands that frame to the pop-out, which docks beside
/// the card, and while it is the open card it reports it, so the arrow points at it (ADEV-868).
/// The row takes its own clicks (its checkbox must keep them), so the frame rides its `onSelect`
/// rather than a tap gesture of the anchor's.
///
/// No surface of its own behind the row: the row is already a card, and a second fill showed as
/// a dark box around each one (ADEV-868).
private struct MacProjectFlatBoardCard: View {
    let task: Task
    let isSelected: Bool
    let onOpen: (CGRect?) -> Void
    let onToggle: () -> Void
    @State private var frame: CGRect?

    var body: some View {
        MacTaskRow(task: task, isEditing: false, editingTitle: .constant(""),
                   isSelected: isSelected,
                   onToggle: onToggle, onCommitEdit: {}, onCancelEdit: {},
                   onSelect: { onOpen(frame) })
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .background(GeometryReader { g in
                Color.clear.preference(key: MacSelectedCardFrameKey.self,
                                       value: isSelected ? g.frame(in: .global) : nil)
            })
    }
}
#endif
