//  MacProjectFlatBoardView.swift
//  Astrid for Mac — a project's board in a sort other than List (ADEV-788; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`), as on iPhone and iPad (ADEV-751): one board on the project's
//  columns, every task in the project's lists once, in the chosen sort. The columns and their cards
//  are the core's `projectView` (`ProjectViewRule.View.columns`). Each card is the list board's own
//  (`MacBoardCard`, ADEV-876), so the two boards look and behave alike.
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
    /// The list a card typed under a column joins (`MacProjectViewPlan.newTaskList`); nil draws
    /// no field (a project with no lists).
    var newTaskList: TaskList? = nil
    /// The project's lists for each column's add-bar popover, and where a pick goes (ADEV-927): a
    /// column's add is the list view's add bar, List row included.
    var listChoices: [TaskList] = []
    var onChooseList: ((String) -> Void)? = nil
    /// What picks the empty columns' art for the day, as a list's id does on its board; nil draws none.
    var artKey: String? = nil
    /// The cached hi-fi empathy frame for an empty column (ADEV-127).
    @ObservedObject private var empathyArt = EmpathyArtService.shared

    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    /// Each card's list members, for its assignee picker, as the list board has them.
    @StateObject private var memberService = ListMemberService.shared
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
        // The assignee picker lists the people it knows about, as the list board fetches its own.
        .task(id: cardListIds) {
            for listId in cardListIds { try? await memberService.fetchMembers(listId: listId) }
        }
    }

    /// Every list a card here acts for, once.
    private var cardListIds: [String] {
        var seen = Set<String>()
        return view.columns.flatMap(\.tasks).map(MacProjectViewPlan.cardListId)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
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
                    ForEach(cards) { task in card(task, in: col) }
                }
                if cards.isEmpty {
                    // The list board's empty column: the day's hi-fi art beside the message (ADEV-876).
                    let art = empathyArt.art(listId: artKey, column: col)
                    AstridSpeechBubble(message: BoardColumnEmptyMessage.decide(col).text, character: art?.image,
                                       density: .compact, marker: art?.marker,
                                       messageIdentifier: "board.column.empty.\(col.id)")
                        .padding(.leading, Theme.spacing16)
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
                               onOpen: { created in onOpenTask(created.id, nil) },
                               listChoices: listChoices, onChooseList: onChooseList)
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

    /// The list board's own card (`MacBoardCard`, ADEV-876): its surface and border, the leading
    /// control, hover, the right-click menu and drag. It drew a list row, which is a card of its own,
    /// so each card sat in a second tile and had none of the board card's interactions.
    private func card(_ task: Task, in col: ProjectBoardColumn) -> some View {
        let listId = MacProjectViewPlan.cardListId(task)
        return MacBoardCard(task: task, column: col, listId: listId,
                            members: memberService.membersByList[listId] ?? [],
                            isSelected: task.id == selectedTaskId, isOpen: task.id == selectedTaskId,
                            onOpen: onOpenTask, onClick: { onOpenTask(task.id, $0) })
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
#endif
