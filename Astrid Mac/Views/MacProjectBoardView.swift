//  MacProjectBoardView.swift
//  Astrid for Mac — a project's board with its lists as rows (AITD-674, web AWTD-1660).
//
//  The columns are the project's own, answered by astrid-core's `board`. Each row asks the core's
//  `projectBoardRow` for that list's cards under the project's columns (AITD-676, CONTRACTS D67):
//  the list's manual order and Done window arrange them, and a role the project has no column for
//  waits in the Inbox. Which lists are rows is the person's choice, saved on the server through
//  the core (`ProjectBoardRowsService`). Cards drag between columns as on a single-list board,
//  through `TaskService.moveToBoardColumn`.
//
//  Each row IS the list's board (ADEV-59): `MacBoardView` asked for the list's row of the project,
//  at a fixed height — column panels with their names and counts, three or four cards that scroll
//  inside each column, and Add a task at the bottom of every column.
//
//  The lanes are the project view's board sorted by List (ADEV-764; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`). The toolbar's List View / Board View switch and, in list view,
//  the sort a list has turn it into one list of the project's tasks (the core's `projectView`),
//  in sections when sorted by List. In board view a sort other than List is one flat board on the
//  project's columns (ADEV-788, `MacProjectFlatBoardView`). The choice is saved with the person's
//  project view (ADEV-766); `MacProjectViewPlan` decides.

#if os(macOS)
import AstridCore
import SwiftUI

struct MacProjectBoardView: View {
    let projectId: String
    /// The task whose details pop-out is open, for the card's selection outline.
    var selectedTaskId: String?
    /// Open a card's task in the detail pop-out, beside the card (its global frame, AITD-679).
    let onOpenTask: (String, CGRect?) -> Void
    /// The open card changing column closes the pop-out and opens it beside the card again, in
    /// whichever lane it is in (ADEV-833).
    var cardMove = MacBoardCardMove()
    /// Several tasks selected with Shift and ⌘, in list view and on the flat board, as in a list
    /// (ADEV-1439). The lanes keep one open card.
    var selectedTaskIds: Set<String> = []
    var selectionEnds = TaskSelection()
    var onSelectionChange: ((TaskSelection) -> Void)? = nil

    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    @StateObject private var listService = ListService.shared
    @StateObject private var rows = ProjectBoardRowsService.shared
    @StateObject private var goalsService = ProjectGoalsService.shared
    @StateObject private var taskService = TaskService.shared
    @State private var isDropTarget = false
    /// New List… from Add list (AITD-681): a list born in this project, then a row here.
    @State private var creatingList = false
    /// The flat board's Done window, kept per project as iOS keeps it (ADEV-788).
    @State private var doneSince: DoneSince = .default
    /// The list picked in the add bar's defaults popover (ADEV-927); nil follows the default list.
    @State private var pickedListId: String?
    private var doneSinceKey: String { "project:\(projectId)" }

    private var listsById: [String: TaskList] {
        Dictionary(listService.lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var rowLists: [TaskList] {
        let byId = listsById
        return rows.rowIds(projectId: projectId).compactMap { byId[$0] }
    }

    /// Lanes or list, from the person's saved project view (ADEV-764).
    private var plan: MacProjectViewPlan {
        MacProjectViewPlan.plan(savedMode: rows.views[projectId]?.viewMode, savedSort: rows.views[projectId]?.sortBy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacProjectFilteredLine(projectId: projectId, onBoard: plan.viewMode == ProjectViewMode.board)
            toolbar
            if plan.showsAddBar, MacProjectViewPlan.addBarPlacement == .top { addBar }
            switch plan {
            case .lanes: lanes
            case .list(let sortBy): listView(sortBy: sortBy)
            case .board(let sortBy): flatBoard(sortBy: sortBy)
            }
            if plan.showsAddBar, MacProjectViewPlan.addBarPlacement == .bottom { addBar }
        }
        .background(isDropTarget ? Theme.bgTertiary : Theme.bgPrimary)
        // A list dragged from the sidebar becomes a row (web `PROJECT_BOARD_LIST_DRAG_TYPE`).
        .dropDestination(for: String.self) { payloads, _ in
            let listIds = payloads.compactMap(ProjectBoardListDrag.listId(from:))
            guard !listIds.isEmpty else { return false }
            for listId in listIds { add(listId) }
            return true
        } isTargeted: { isDropTarget = $0 }
        .task(id: projectId) { await rows.load(projectId: projectId) }
        .task(id: projectId) { await goalsService.load(projectId: projectId) }
        .task(id: projectId) { doneSince = DoneSince.load(listId: doneSinceKey, userId: AuthManager.shared.userId) }
        .onChange(of: doneSince) { _, since in since.save(listId: doneSinceKey, userId: AuthManager.shared.userId) }
        .accessibilityIdentifier("projectBoard")
    }

    /// The board sorted by List: a lane per list.
    private var lanes: some View {
            // Rows stack and scroll down; each row's columns scroll across on their own, as the
            // list's board does, and its cards scroll inside the fixed-height column (ADEV-59).
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if rowLists.isEmpty {
                        Text(NSLocalizedString("project_mode.board_empty", comment: ""))
                            .macFont(.callout).foregroundStyle(Theme.textMuted)
                            .padding(AstridTokens.Space.s16)
                            .accessibilityIdentifier("projectBoard.empty")
                    }
                    ForEach(rowLists) { list in
                        MacProjectBoardRow(projectId: projectId, list: list, selectedTaskId: selectedTaskId,
                                           onRemove: { remove(list) }, onOpenTask: onOpenTask, cardMove: cardMove,
                                           keeps: laneKeeps(list))
                    }
                }
            }
            .macScrollBars(showScrollBars)
            .scrollContentBackground(.hidden)
    }

    /// List view (ADEV-764): every task in the project's lists, each once, with its lists as chips,
    /// in sections when sorted by List. The arrangement is the core's `projectView`.
    private func listView(sortBy: String) -> some View {
        let sections = arranged(sortBy: sortBy)?.sections ?? []
        // Each task once: sorted by List it can be in two sections.
        let shown = TouchSelection.rows(shown: sections.flatMap(\.tasks), held: [:]).map(\.id)
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: .zero) {
                if sections.allSatisfy({ $0.tasks.isEmpty }) {
                    Text(EmptyListCopy.project(ProjectService.shared.project(id: projectId), canAdd: addsTo != nil,
                                               filtered: filtersHideEverything(sortBy: sortBy)))
                        .macFont(.callout).foregroundStyle(Theme.textMuted)
                        .padding(AstridTokens.Space.s16)
                }
                ForEach(sections) { section in
                    if let title = section.title {
                        Text(verbatim: title).macFont(.headline).foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, MacLayout.boardPadding)
                            .padding(.top, AstridTokens.Space.s16)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.tasks) { task in
                        MacTaskRow(task: task, viewingProjectId: projectId,
                                   isEditing: false, editingTitle: .constant(""),
                                   isSelected: task.id == selectedTaskId || selectedTaskIds.contains(task.id),
                                   onToggle: { toggle(task) }, onCommitEdit: {}, onCancelEdit: {},
                                   onSelect: {
                                       MacBoardSelection.click(task.id, selection: selectedTaskIds, ends: selectionEnds,
                                                               column: shown, board: shown,
                                                               onSelectionChange: onSelectionChange) { onOpenTask(task.id, nil) }
                                   })
                    }
                }
            }
        }
        .macScrollBars(showScrollBars)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("projectView.list")
    }

    /// The core's add-bar answer (ADEV-828, spec rule 7; ADEV-933): the list a typed task joins
    /// and the popover's List row.
    private var quickAdd: ProjectViewRule.NewTask? {
        MacProjectViewPlan.newTask(projectId: projectId, picked: pickedListId,
                                   savedListIds: rows.answers[projectId]?.savedListIds,
                                   lists: listService.lists,
                                   filterInLists: rows.filterInLists(projectId: projectId),
                                   defaultListId: rows.defaultListId(projectId: projectId))
    }

    /// The list a task typed into the add bar joins.
    private var newTaskList: TaskList? { quickAdd?.list(in: listService.lists) }

    /// The popover's List row: the core's choices, empty when it is not drawn.
    private var listRow: [TaskList] { quickAdd?.listRow(lists: listService.lists) ?? [] }

    /// The list the add bar adds to, or nil where the composer's gate does not let this person add
    /// (ADEV-962). The bar and the empty project's words both ask it (ADEV-1535).
    private var addsTo: TaskList? {
        guard let target = newTaskList, MacAddTaskBar.mayAdd(to: target, choosingFrom: listRow) else { return nil }
        return target
    }

    /// List view's add bar (ADEV-828): the list column's own bar, adding into the list the core
    /// picks. No "Adding to" menu over it (ADEV-876, `MacProjectViewPlan.offersAddToListMenu`): the
    /// project's default list is where a new task goes, as a list's own views have no such menu.
    @ViewBuilder private var addBar: some View {
        if let target = addsTo {
            MacQuickAddBar(selectedListId: target.id, selectionIsVirtual: false, list: target,
                           placement: MacProjectViewPlan.addBarPlacement,
                           focusKey: "\(projectId)|\(target.id)",
                           onOpen: { onOpenTask($0.id, nil) },
                           listChoices: listRow,
                           onChooseList: { pickedListId = $0 })
        }
    }

    /// Board view in a sort other than List (ADEV-788): one board on the project's columns, with
    /// Add a task under each column into the list the core picks (ADEV-828).
    @ViewBuilder private func flatBoard(sortBy: String) -> some View {
        if let view = arranged(sortBy: sortBy, viewMode: ProjectViewMode.board) {
            MacProjectFlatBoardView(view: view, doneSince: $doneSince, selectedTaskId: selectedTaskId,
                                    onOpenTask: onOpenTask, newTaskList: newTaskList,
                                    listChoices: listRow,
                                    onChooseList: { pickedListId = $0 },
                                    artKey: "project:\(projectId)",
                                    selectedTaskIds: selectedTaskIds, selectionEnds: selectionEnds,
                                    onSelectionChange: onSelectionChange)
        } else {
            Spacer()
        }
    }

    /// The cards the project's filters leave on `list`'s lane; nil draws them all (ADEV-1440).
    private func laneKeeps(_ list: TaskList) -> Set<String>? {
        ProjectViewRule.laneKeeps(
            projectId: projectId, listId: list.id,
            view: rows.savedView(projectId: projectId, sortBy: rows.sortBy(projectId: projectId)),
            lists: listService.lists, tasks: taskService.tasks,
            currentUserId: AuthManager.shared.userId, now: Date())
    }

    /// Whether an empty list view is the filters' doing (ADEV-1520).
    private func filtersHideEverything(sortBy: String) -> Bool {
        ProjectViewRule.filtersHideEverything(
            projectId: projectId, savedListIds: rows.answers[projectId]?.savedListIds,
            view: rows.savedView(projectId: projectId, sortBy: sortBy),
            lists: listService.lists, tasks: taskService.tasks, currentUserId: AuthManager.shared.userId, now: Date())
    }

    /// The core's view of the project, or nil when it could not answer.
    private func arranged(sortBy: String, viewMode: String = ProjectViewMode.list) -> ProjectViewRule.View? {
        do {
            return try ProjectViewRule.build(
                projectId: projectId, savedListIds: rows.answers[projectId]?.savedListIds,
                lists: listService.lists, tasks: taskService.tasks,
                view: rows.savedView(projectId: projectId, sortBy: sortBy),
                viewMode: viewMode,
                customStates: BoardColumnStates.of(projectId: projectId, projects: ProjectService.shared.projects,
                                                   lists: listService.lists),
                currentUserId: AuthManager.shared.userId, wide: true, now: Date())
        } catch {
            AppLog.debug("❌ [MacProjectBoardView] projectView failed: \(error)")
            return nil
        }
    }

    /// As the list's checkbox does: undoable, and a failure is reported, never swallowed.
    private func toggle(_ task: Task) {
        // The cached task, not the chip-carrying copy: completion goes through the one door.
        let held = taskService.tasksById[task.id] ?? task
        MacUndoCoordinator.shared.record(MacUndo.completeStep(previous: [held.id: held.completed], to: !held.completed))
        AppActions.toggleCompleted(held)
    }

    /// What is left over the board once the view controls moved to the title bar (ADEV-876): a
    /// failed save, and Add list on the lanes, the one view whose rows are lists.
    @ViewBuilder private var toolbar: some View {
        let failed = rows.saveFailed == projectId
        if failed || plan == .lanes {
            HStack(spacing: AstridTokens.Space.s12) {
                Spacer()
                if failed {
                    Text(NSLocalizedString("project_mode.board_save_failed", comment: ""))
                        .macFont(.caption).foregroundStyle(Theme.errorInk)
                }
                if plan == .lanes { addListMenu }
            }
            .padding(.horizontal, MacLayout.boardPadding)
            .padding(.top, AstridTokens.Space.s8)
        }
    }

    private var addListMenu: some View {
        let byId = listsById
        let candidates = rows.candidateIds(projectId: projectId).compactMap { byId[$0] }
        return Menu {
            if candidates.isEmpty {
                Text(NSLocalizedString("project_mode.board_no_candidates", comment: ""))
            }
            ForEach(candidates) { list in
                Button(list.name) { add(list.id) }
            }
            if MacListProjectControl.offersNewList(in: projectId, moves: listService.projectMoves(listId: nil)) {
                Divider()
                Button(NSLocalizedString("projects.new_list", comment: "")) { creatingList = true }
                    .accessibilityIdentifier("projectBoard.newList")
            }
        } label: {
            Label(NSLocalizedString("project_mode.board_add_list", comment: ""), systemImage: "plus")
        }
        .fixedSize()
        .disabled(!rows.canAddRow(projectId: projectId))
        .accessibilityIdentifier("projectBoard.addList")
        .sheet(isPresented: $creatingList) {
            if let project = ProjectService.shared.project(id: projectId) {
                MacNewListInProjectSheet(project: project) { list in
                    _Concurrency.Task {
                        await rows.load(projectId: projectId)
                        await rows.addRow(projectId: projectId, listId: list.id)
                    }
                }
            }
        }
    }

    private func add(_ listId: String) {
        _Concurrency.Task { await rows.addRow(projectId: projectId, listId: listId) }
    }

    private func remove(_ list: TaskList) {
        _Concurrency.Task { await rows.removeRow(projectId: projectId, listId: list.id) }
    }
}

/// A project's List/Board switch and sort, in the window title bar where a list has its picker and
/// sort (ADEV-876): the same icon-only segmented picker, with the list's glyphs. They were a strip
/// over the board, with words, so a project's board did not look like a list's (ADEV-764, ADEV-788).
struct MacProjectViewControls: View {
    let projectId: String
    /// The project was left or deleted from its settings.
    var onGone: () -> Void = {}
    @StateObject private var rows = ProjectBoardRowsService.shared

    private var plan: MacProjectViewPlan {
        MacProjectViewPlan.plan(savedMode: rows.views[projectId]?.viewMode, savedSort: rows.views[projectId]?.sortBy)
    }

    var body: some View {
        HStack(spacing: AstridTokens.Space.s8) {
            Picker(NSLocalizedString("mac.view", comment: ""), selection: Binding(
                get: { plan.viewMode },
                set: { mode in _Concurrency.Task { await rows.saveViewMode(mode, projectId: projectId) } })) {
                Label(NSLocalizedString("mac.view_list", comment: ""),
                      systemImage: MacViewMode.symbol(for: .list)).tag(ProjectViewMode.list)
                Label(NSLocalizedString("mac.view_board", comment: ""),
                      systemImage: MacViewMode.symbol(for: .board)).tag(ProjectViewMode.board)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("projectView.mode")
            // In both views (ADEV-788): in board view a sort other than List is the flat board.
            Menu {
                Picker(NSLocalizedString("lists.sort_by", comment: ""), selection: Binding(
                    get: { MacProjectViewPlan.menuSort(savedSort: rows.views[projectId]?.sortBy) },
                    set: { sort in _Concurrency.Task { await rows.saveSort(sort, projectId: projectId) } })) {
                    ForEach(sorts) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(NSLocalizedString("actions.sort", comment: ""), systemImage: "arrow.up.arrow.down")
            }
            .help(NSLocalizedString("mac.sort_tasks", comment: ""))
            .accessibilityIdentifier("projectView.sort")
            MacProjectFilterButton(projectId: projectId)
            MacProjectSettingsButton(projectId: projectId, onGone: onGone)   // ADEV-1679
        }
        .labelStyle(.iconOnly)
    }

    /// The core's sorts for a project (ADEV-1440); they name no list, so none is handed over.
    private var sorts: [ListSortFilterChoices.Choice] {
        ListSortFilterChoices.choices(.sortBy, in: rows.sortFilterRows(
            projectId: projectId, lists: [], projects: [], wide: true))
    }
}

/// One list's row: its header, then the list's own board under the project's columns (ADEV-59).
struct MacProjectBoardRow: View {
    let projectId: String
    let list: TaskList
    let selectedTaskId: String?
    let onRemove: () -> Void
    let onOpenTask: (String, CGRect?) -> Void
    var cardMove = MacBoardCardMove()
    /// The cards the project's filters leave here; nil is every card (ADEV-1440).
    var keeps: Set<String>?

    /// The list's own board, under the project's columns, told about the open card's moves (ADEV-833).
    var board: MacBoardView {
        MacBoardView(listId: list.id, selectedTaskId: selectedTaskId, onOpenCard: onOpenTask, cardMove: cardMove,
                     rowOfProjectId: projectId, columnHeight: MacLayout.projectBoardRowHeight, keeps: keeps)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AstridTokens.Space.s8) {
                MacListIcon(list: list, size: 14)
                Text(list.name).macFont(.headline).foregroundStyle(Theme.textPrimary)
                Button(action: onRemove) {
                    Image(systemName: "xmark").macFont(.caption)
                }
                .buttonStyle(.borderless)
                .help(String(format: NSLocalizedString("project_mode.board_remove_row", comment: ""), list.name))
                .accessibilityLabel(String(format: NSLocalizedString("project_mode.board_remove_row", comment: ""), list.name))
                .accessibilityIdentifier("projectBoard.removeRow")
            }
            .padding(.horizontal, MacLayout.boardPadding)
            .padding(.top, MacLayout.boardPadding)
            board
        }
        .accessibilityIdentifier("projectBoard.row.\(list.id)")
    }
}
#endif
