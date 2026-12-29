import SwiftUI

/// Renders a project's status board: virtual Inbox + real status lists +
/// virtual Done. Columns are full-screen-wide and snap one at a time
/// (paging) — cards drag-drop between columns via SwiftUI's Transferable
/// API. Mirrors `components/project-status-board.tsx` on the web.
///
/// The view observes the canonical singletons (TaskService, ListService,
/// ProjectService) so it stays in sync with the rest of the app and
/// supports offline cache hydration. The scrolling itself is `PagedBoard`'s, shared with the
/// project view's board (ADEV-874).
struct ProjectStatusBoardView: View {
    /// The project being rendered. Identified by id alone so the board
    /// can render before the Project model has been pulled from
    /// /api/v1/projects — status lists already live on ListService.lists
    /// keyed by projectId, so that's the only thing the column derivation
    /// needs.
    let projectId: String

    /// The list the board was opened from (ADEV-3). Its cards are the board's, its manual order
    /// and Done window arrange them, and a column's "+ Add task" files into it. nil only where the
    /// shell has no list of the project yet.
    var listId: String?

    /// Called when the user swipes left-to-right while on the left-most column —
    /// there's nothing further left to scroll to, so it opens the shell sidebar
    /// (matching a regular list). Provided by the parent (TaskListView.onMenuTap).
    var onOpenSidebar: (() -> Void)?

    /// How to open a tapped card: the details panel beside it on iPad, the push on iPhone
    /// (`BoardCardCallout.route`, AITD-679). nil falls back to the full-screen presenter.
    var onTaskTap: ((Task) -> Void)?

    /// The task currently shown in the side panel, if any. When set, the board
    /// snaps to the column that contains it so the user sees where it lives
    /// (e.g. opening a done task scrolls the board to the Done column).
    var selectedTaskId: String?

    /// What pulling a column down runs — the list's own refresh (AITD-670).
    var onRefresh: (() async -> Void)?

    @StateObject private var taskService = TaskService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var goalsService = ProjectGoalsService.shared
    /// The columns and their cards, as astrid-core draws them (AITD-461): asked off the main
    /// thread, re-asked when tasks, lists or projects change, the last answer kept on screen.
    @StateObject private var board = BoardModel()
    @State private var dropError: String? = nil

    /// What the core is asked for: the board's list, whose manual order and Done window arrange
    /// the cards, or the project alone when this client has no list of it yet.
    private var boardQuery: BoardModel.Query {
        BoardModel.Query(listId: projectDomainList?.id, projectId: projectId,
                         doneSince: doneSince.wireValue())
    }

    /// How far back Done goes — the period its header names (ADEV-131). Part of what the core is
    /// asked, so Done holds every card finished since it rather than the list's window (ADEV-140).
    @State private var doneSince: DoneSince = .default

    /// What `doneSince` is saved under: the board's list, else the project.
    private var doneSinceKey: String { projectDomainList?.id ?? projectId }

    private var columns: [ProjectBoardColumn] {
        board.columns.map(\.column)
    }

    /// The board's list: the one it was opened from (ADEV-3). It used to be the project's FIRST
    /// domain list, which stopped being the same thing once a project held several lists — the
    /// order, the Done window and every "+ Add task" went to whichever list came first.
    private var projectDomainList: TaskList? {
        Self.boardList(openedListId: listId, projectId: projectId, lists: listService.lists)
    }

    /// The opened list when it is a domain list of this project; otherwise the project's first in
    /// core's order (ADEV-1280), for a shell that opened the board without one.
    static func boardList(openedListId: String?, projectId: String, lists: [TaskList]) -> TaskList? {
        if let openedListId,
           let opened = lists.first(where: { $0.id == openedListId }),
           opened.projectId == projectId, opened.isDomainList {
            return opened
        }
        let first = try? ProjectViewRule.newTaskListId(projectId: projectId, savedListIds: nil,
                                                       lists: lists, defaultListId: nil)
        return lists.first { $0.id == first }
    }

    /// A column's cards: the core's ids, drawn from the service's own tasks. Subtasks are not
    /// cards and Done holds recent work only — the core's decisions (CONTRACTS D43).
    private func tasksFor(_ column: ProjectBoardColumn) -> [Task] {
        guard let answered = board.columns.first(where: { $0.id == column.id }) else { return [] }
        return BoardModel.cards(answered, in: taskService.tasksById)
    }

    /// Several cards selected by touch (ADEV-1439), as a list's rows are.
    @State private var touchSelection = TouchSelection()

    private var touchScope: TouchSelectionScope {
        TouchSelectionScope($touchSelection, rows: columns.flatMap {
            BoardColumnView.kept(tasksFor($0), in: $0, since: doneSince)
        })
    }

    var body: some View {
        let touch = touchScope
        return PagedBoard(columns: columns, selectedTaskId: selectedTaskId,
                   columnOf: { board.columnId(of: $0) }, onOpenSidebar: onOpenSidebar) { column, onDragMoved in
            BoardColumnView(
                column: column,
                tasks: tasksFor(column),
                selectedList: projectDomainList,
                onDropAt: { payload, index in
                    handleDrop(payload: payload, into: column, at: index)
                },
                // A tap opens the details the way a row does: the panel beside
                // the card on iPad, the push on iPhone (AITD-679). The full-screen presenter is
                // iOS's fallback; the Mac always passes `onTaskTap`.
                onOpenCard: { task in
                    if let onTaskTap { onTaskTap(task); return }
                    #if os(iOS)
                    TaskPresenter.shared.showTask(task)
                    #endif
                },
                selectedTaskId: selectedTaskId,
                onDragMoved: onDragMoved,
                onRefresh: onRefresh,
                doneSince: $doneSince,
                touch: touch
            )
        }
        .safeAreaInset(edge: .bottom, spacing: .zero) { TouchSelectionFooter(scope: touch) { EmptyView() } }
        .touchSelectionHost(touch)
        .task(id: doneSinceKey) {
            doneSince = DoneSince.load(listId: doneSinceKey, userId: AuthManager.shared.userId)
        }
        .onChange(of: doneSince) { _, since in
            since.save(listId: doneSinceKey, userId: AuthManager.shared.userId)
        }
        .task(id: boardQuery) { board.update(boardQuery) }
        .task(id: projectId) { await goalsService.load(projectId: projectId) }
        .alert(NSLocalizedString("board.move_failed", comment: "Couldn't move task"),
               isPresented: .constant(dropError != nil), presenting: dropError) { _ in
            Button(NSLocalizedString("actions.ok", comment: "OK")) { dropError = nil }
        } message: { error in
            Text(error)
        }
    }

    private func handleDrop(payload: BoardCardPayload,
                            into column: ProjectBoardColumn,
                            at targetIndex: Int) {
        guard let task = taskService.tasksById[payload.taskId],
              let domainList = projectDomainList else { return }

        // Light haptic to confirm the drop registered.
        Haptics.impact(.light)

        // The move and the card's new place in the list's manual order, in one core command
        // (AITD-461): completion first through the completion service (a repeating card dropped
        // on Done rolls forward — ASTRID.md rule 2), then the column, then the order, with the
        // list's sort set to manual so the order shows.
        // Into Waiting, the core may ask what the task waits for (AITD-631): the presenter shows
        // the prompt and drops the card again with the answer; Cancel leaves it where it was.
        _Concurrency.Task {
            do {
                try await WaitingPromptPresenter.shared.move(task) { wait in
                    try await taskService.dropOnBoard(taskId: payload.taskId, columnId: column.id,
                                                      listId: domainList.id, index: targetIndex, wait: wait)
                }
            } catch {
                await MainActor.run {
                    self.dropError = error.localizedDescription
                }
            }
        }
    }

}
