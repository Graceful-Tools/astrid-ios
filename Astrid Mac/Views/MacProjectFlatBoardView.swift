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
import AstridCore
import SwiftUI

struct MacProjectFlatBoardView: View {
    let view: ProjectViewRule.View
    /// Done's window, kept per project as iOS does (`ProjectTasksView.doneSinceKey`).
    @Binding var doneSince: DoneSince
    var selectedTaskId: String?
    let onOpenTask: (String, CGRect?) -> Void
    /// The list a card typed under a column joins (`MacProjectViewPlan.newTask`); nil draws
    /// no field (a project with no lists).
    var newTaskList: TaskList? = nil
    /// The project's lists for each column's add-bar popover, and where a pick goes (ADEV-927): a
    /// column's add is the list view's add bar, List row included.
    var listChoices: [TaskList] = []
    var onChooseList: ((String) -> Void)? = nil
    /// What picks the empty columns' art for the day, as a list's id does on its board; nil draws none.
    var artKey: String? = nil
    /// Several cards selected, as on a list's board (ADEV-1439, `MacBoardSelection`).
    var selectedTaskIds: Set<String> = []
    var selectionEnds = TaskSelection()
    var onSelectionChange: ((TaskSelection) -> Void)? = nil

    /// What the cards draw as selected: the whole selection, or the one open card.
    private var selection: Set<String> { selectedTaskIds.union(selectedTaskId.map { [$0] } ?? []) }
    /// Every card drawn, in board order.
    private var boardIds: [String] { view.columns.flatMap(cards).map(\.id) }

    private func cards(of column: ProjectViewRule.BoardColumn) -> [Task] {
        column.column.kind == .done ? doneSince.filter(column.tasks) : column.tasks
    }

    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    /// Each card's list members, for its assignee picker, as the list board has them.
    @StateObject private var memberService = ListMemberService.shared
    @State private var boardWidth: CGFloat = 0

    private var columnWidth: CGFloat {
        MacLayout.boardColumnWidth(columnCount: view.columns.count, availableWidth: boardWidth)
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: MacLayout.boardColumnSpacing) {
                let boardIds = boardIds
                ForEach(view.columns) { column in columnView(column, boardIds: boardIds).id(column.id) }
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

    /// The list board's own column (`MacBoardColumn`, ADEV-955): header, scrolling cards, the empty
    /// column's art, the add field (ADEV-828), the panel and the drop target.
    private func columnView(_ column: ProjectViewRule.BoardColumn, boardIds: [String]) -> some View {
        let col = column.column
        let cards = cards(of: column)
        let columnIds = cards.map(\.id)
        return MacBoardColumn(
            column: col, count: cards.count, doneSince: $doneSince, width: columnWidth, artKey: artKey,
            onDrop: { taskId in
                // Dragging one card of a multi-selection moves all of it, as on a list's board.
                let targets = MacBoardSelection.targets(of: taskId, selection: selection, board: boardIds)
                return targets.count > 1 ? drop(all: targets, onto: column) : drop(taskId, onto: column)
            },
            cards: { ForEach(cards) { task in card(task, in: col, columnIds: columnIds, boardIds: boardIds) } },
            footer: {
                // Only where the composer's gate lets this person add (ADEV-962).
                if let list = newTaskList, MacAddTaskBar.mayAdd(to: list, choosingFrom: listChoices) {
                    MacQuickAddBar(selectedListId: list.id, selectionIsVirtual: false, list: list,
                                   column: col, style: .boardColumn,
                                   onOpen: { created in onOpenTask(created.id, nil) },
                                   listChoices: listChoices, onChooseList: onChooseList)
                }
            })
        .accessibilityIdentifier("projectView.board.column.\(col.id)")
    }

    /// The list board's own card (`MacBoardCard`, ADEV-876): its surface and border, the leading
    /// control, hover, the right-click menu and drag. It drew a list row, which is a card of its own,
    /// so each card sat in a second tile and had none of the board card's interactions.
    private func card(_ task: Task, in col: ProjectBoardColumn, columnIds: [String],
                      boardIds: [String]) -> some View {
        let listId = MacProjectViewPlan.cardListId(task)
        let targets = MacBoardSelection.targets(of: task.id, selection: selection, board: boardIds)
        return MacBoardCard(task: task, column: col, listId: listId,
                            members: memberService.membersByList[listId] ?? [],
                            isSelected: MacBoardSelection.isSelected(task.id, selection: selection),
                            isOpen: task.id == selectedTaskId,
                            selectionActions: MacBoardCard.selectionActions(on: targets) { onSelectionChange?(TaskSelection()) },
                            onOpen: onOpenTask,
                            onClick: { frame in
                                MacBoardSelection.click(task.id, selection: selection, ends: selectionEnds,
                                                        column: columnIds, board: boardIds,
                                                        onSelectionChange: onSelectionChange) { onOpenTask(task.id, frame) }
                            })
    }

    /// Several cards dropped on a column: the core's plan says which it reaches (a card with nothing
    /// to wait on is skipped from Waiting, and the banner says so), and each moves as one would.
    private func drop(all ids: [String], onto column: ProjectViewRule.BoardColumn) -> Bool {
        let tasks = ids.compactMap { TaskService.shared.tasksById[$0] }
        for task in MacAppModel.reachable(tasks, MacBoardSelection.moveAction(columnId: column.id)) {
            guard case .status(let columnId) = MacProjectViewPlan.drop(task, onto: column, in: view) else { continue }
            AppActions.perform("Move task") {
                try await TaskService.shared.moveToBoardColumn(taskId: task.id, columnId: columnId)
            }
        }
        return true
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
