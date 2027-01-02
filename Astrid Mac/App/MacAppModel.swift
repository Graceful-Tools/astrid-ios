//  MacAppModel.swift
//  Astrid for Mac — lightweight app-shell state (palette visibility + command registry).
//
//  Shell state only — no business logic. Commands route through the shared services.

#if os(macOS)
import AstridCore
import SwiftUI
import Combine
import AppKit

final class MacAppModel: ObservableObject {
    static let shared = MacAppModel()

    @Published var showPalette = false
    @Published var showShortcutsHelp = false
    /// Current content selection, mirrored from MacRootView so menu/shortcut commands can act on it.
    @Published var selectedListId: String?
    @Published var selectedTaskIds: Set<String> = []
    /// Selection *requested* by the palette; MacRootView applies then clears these (Task 5003c622).
    @Published var requestedListId: String?
    @Published var requestedTaskId: String?
    /// The list whose messages were asked for; `MacMessagesOpening` shows them, then clears it (ADEV-1704).
    @Published var requestedMessagesListId: String?

    /// A view-level shortcut request (select/rename/open/cycle/focus). Carries a nonce so repeated
    /// identical requests still fire `onChange`. MacRootView + MacTaskDetailView observe it (9a60b697).
    struct ShortcutRequest: Equatable {
        let nonce: Int
        let kind: Kind
        enum Kind: Equatable {
            case selectAdjacent(Int)   // -1 previous, +1 next
            case cycleList
            case beginRename
            case openWindow
            case focus(MacShortcutEffect.FocusField)
            // Menu-bar ⌘ equivalents (e0412a64): the web has these, the Mac menus did not.
            case focusSearch
            case setContentMode(String)   // "list" | "board" | "chat"
            case showFilters
        }
    }
    @Published var shortcutRequest: ShortcutRequest?
    private var shortcutNonce = 0
    @MainActor private func emit(_ kind: ShortcutRequest.Kind) {
        shortcutNonce += 1
        shortcutRequest = ShortcutRequest(nonce: shortcutNonce, kind: kind)
    }

    let registry = CommandRegistry()

    /// Navigate the main window to a list (from the command palette).
    @MainActor func openList(_ id: String) { requestedListId = id }
    /// Navigate the main window to a list's messages (from the bell or a system notification).
    @MainActor func openMessages(listId: String) { requestedMessagesListId = listId }
    /// Open a project (from the command palette), as its sidebar header does (ADEV-1692).
    @MainActor func openProject(_ id: String) { requestedListId = MacProjectSelection.tag(projectId: id) }
    /// Navigate to a task within its list (from the command palette).
    @MainActor func openTask(listId: String?, taskId: String) {
        if let listId { requestedListId = listId }
        guard TaskService.shared.tasksById[taskId] == nil else {
            requestedTaskId = taskId
            return
        }
        // Not on this Mac yet: the detail draws only what the service holds, so fetch it first.
        _Concurrency.Task {
            requestedTaskId = (try? await TaskService.shared.taskToOpen(id: taskId))?.id ?? taskId
        }
    }

    /// Bare-key/menu actions the Mac app performs — the FULL shared table (9a60b697). Kept as an
    /// exhaustive set so `perform` and the ⌘/ help sheet never advertise a key that does nothing.
    static let handledActions: Set<ShortcutAction> = Set(ShortcutAction.allCases)

    /// Route a resolved shortcut/menu action to the shared services. Returns true if handled.
    /// Menus and the bare-key monitor both call this so the two stay identical (Task cdfbd79f).
    @MainActor @discardableResult
    func perform(_ action: ShortcutAction) -> Bool {
        // Pure data mutations (priority / due shifts / clear-due / unassign) apply to the selection.
        if let effect = MacShortcutEffect.dataEffect(for: action) {
            applyData(effect)
            return true
        }
        // Field-focus actions (d/i/s/c) route to the detail view.
        if let field = MacShortcutEffect.focusField(for: action) {
            emit(.focus(field))
            return true
        }
        switch action {
        case .newTask:       requestNewTask()
        case .completeTask:  completeSelectedTasks()
        case .deleteTask:    deleteSelectedTasks()
        case .showShortcuts: showShortcutsHelp = true
        case .editTitle:     emit(.beginRename)
        case .togglePanel:   emit(.openWindow)
        case .cycleFilters:  emit(.cycleList)
        case .selectPrevious: emit(.selectAdjacent(-1))
        case .selectNext:     emit(.selectAdjacent(1))
        default: return false   // unreachable: every action is covered above
        }
        return true
    }

    /// Set `priority` (0–3) on `tasks` — the priority shortcut and the bulk menu (AITD-532).
    /// The rows change on the tap: the write queues behind earlier ones on the main actor, and
    /// waiting for it is the stall `OptimisticPriorityTests` describes.
    @MainActor static func setPriority(_ priority: Int, on all: [Task]) {
        let tasks = reachable(all, .setPriority)
        if let level = Task.Priority(rawValue: priority) {
            for t in tasks { TaskService.shared.applyOptimisticPriority(taskId: t.id, priority: level) }
        }
        AppActions.perform("Set priority") {
            for t in tasks { _ = try await TaskService.shared.updateTask(taskId: t.id, priority: priority, task: t) }
        }
    }

    /// The selected tasks an action reaches (ADEV-706): astrid-core's skip rule drops the ones the
    /// person may not edit, and the one line saying so goes in the existing banner. A single task
    /// is never planned, so one edit behaves exactly as before.
    @MainActor static func reachable(_ tasks: [Task], _ action: SelectionPlanAction) -> [Task] {
        let answer = BulkSelection.reachable(tasks, action: action, lists: ListService.shared.lists,
                                             userId: AuthManager.shared.userId)
        if let notice = answer.notice { AppErrorCenter.shared.show(notice) }
        return answer.tasks
    }

    /// Delete asks once, with the count, when more than one task is selected (ADEV-706).
    @MainActor static func confirmDelete(count: Int) -> Bool {
        guard let copy = BulkSelection.deleteConfirmation(count: count) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = copy.title
        alert.informativeText = copy.message
        alert.addButton(withTitle: copy.confirm)
        alert.addButton(withTitle: CompletionConfirmation.cancelLabel)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Apply a pure task-data effect to every selected task through the canonical service.
    @MainActor private func applyData(_ effect: MacShortcutEffect.DataEffect) {
        guard !selectedTaskIds.isEmpty else { return }
        let all = TaskService.shared.tasks
        if case .priority(let p) = effect {
            Self.setPriority(p, on: selectedTaskIds.compactMap { id in all.first { $0.id == id } })
            return
        }
        let action: SelectionPlanAction = switch effect {
        case .shiftDueDays, .clearDueDate: .setDueDate
        case .assignNoOne: .setAssignee
        default: .setPriority   // indent/outdent: an edit like any other
        }
        let ids = Self.reachable(all.filter { selectedTaskIds.contains($0.id) }, action).map(\.id)
        for id in ids {
            guard let t = all.first(where: { $0.id == id }) else { continue }
            // Keyboard actions report failures like every other write — a shortcut that silently
            // does nothing is indistinguishable from one that is not wired up (task f1f0cb13).
            AppActions.perform("Update task") {
                switch effect {
                case .priority:
                    break   // handled above, before the write
                case .shiftDueDays(let d):
                    let newDue = MacShortcutEffect.shiftedDueDate(current: t.dueDateTime, days: d, today: Date())
                    _ = try await TaskService.shared.updateTask(taskId: id, dueDateTime: newDue, task: t)
                case .clearDueDate:
                    _ = try await TaskService.shared.updateTask(taskId: id, dueDateTime: .distantPast, task: t)
                case .assignNoOne:
                    _ = try await TaskService.shared.updateTask(taskId: id, assigneeId: "", task: t)
                case .outdent, .indent:
                    // The SAME rules the drag uses, so a keystroke and a drag cannot mean
                    // two different things. Resolving indent needs the rendered order,
                    // because it nests under the previous SIBLING, not the row above.
                    let byId = TaskService.shared.tasksById
                    let outcome = effect == .outdent
                        ? DragNesting.outdent(t, byId: byId)
                        : DragNesting.indent(t, in: all, byId: byId)
                    // nil means the task has nowhere to go — never a write.
                    if let parentId = DragNesting.parentIdToWrite(for: outcome) {
                        _ = try await TaskService.shared.updateTask(taskId: id, task: t,
                                                                    parentTaskId: parentId)
                    }
                }
            }
        }
    }

    @MainActor func requestNewTask() { openQuickAdd() }

    /// Manual refresh (0f525a89) — one action behind ⌘R, the toolbar button and the palette, so
    /// the three routes cannot drift. Full sync, not quick: quick only pushes the outbox and
    /// fetches nothing, which is a refresh that refreshes nothing.
    @MainActor func refreshNow() {
        // Before the guard: a sync already running, or no network, hides as many tasks (ADEV-1740).
        FilteredLineVisibility.shared.peek()
        guard MacRefresh.isEnabled(isOnline: NetworkMonitor.shared.isConnected,
                                   isSyncing: SyncManager.shared.isSyncing) else { return }
        AppActions.perform("Refresh") {
            try await SyncManager.shared.performFullSync(includeUserTasks: true)
        }
    }

    private var viewRefreshGate = MacViewRefreshGate()

    /// Viewing a list or returning to the app (AITD-570). A background pass, so it never waits
    /// behind one in flight. The gate decides whether one is due.
    @MainActor func refreshOnView(now: Date = Date()) {
        let sync = SyncManager.shared
        guard viewRefreshGate.admit(isOnline: NetworkMonitor.shared.isConnected,
                                    isSyncing: sync.isSyncing,
                                    lastSync: sync.lastSyncDate, now: now) else { return }
        _Concurrency.Task {
            try? await sync.performFullSync(includeUserTasks: true, isUserInitiated: false)
        }
    }

    /// Menu-bar ⌘ commands (e0412a64). MacRootView owns the selection/content state, so these
    /// travel as requests rather than being mutated from the menu.
    @MainActor func requestSearch() { emit(.focusSearch) }
    @MainActor func requestContentMode(_ mode: String) { emit(.setContentMode(mode)) }
    @MainActor func requestFilters() { emit(.showFilters) }

    @MainActor func completeSelectedTasks() {
        let ids = selectedTaskIds
        guard !ids.isEmpty else { return }
        // A task that is not yours — someone else's or nobody's — asks first (ADEV-70), as web's
        // complete-task shortcut does. One question for the selection, naming the first such task.
        let selected = Self.reachable(TaskService.shared.tasks.filter { ids.contains($0.id) }, .complete)
        guard !selected.isEmpty else { return }
        if let first = selected.first(where: {
            TaskLeadingControl.completionNeedsConfirmation(assigneeId: $0.assigneeId,
                                                           currentUserId: AuthManager.shared.userId,
                                                           completed: $0.completed)
        }) {
            let alert = NSAlert()
            alert.messageText = CompletionConfirmation.title
            alert.informativeText = CompletionConfirmation.message(
                assigneeLabel: CompletionConfirmation.assigneeLabel(for: first))
            alert.addButton(withTitle: CompletionConfirmation.confirmLabel)
            alert.addButton(withTitle: CompletionConfirmation.cancelLabel)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let byId = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, $0.completed) })
        MacUndoCoordinator.shared.record(MacUndo.completeStep(previous: byId, to: true))
        let reached = selected.map(\.id)
        AppActions.perform("Complete tasks") {
            for id in reached { _ = try await TaskService.shared.completeTask(id: id, completed: true) }
        }
    }

    @MainActor func deleteSelectedTasks() {
        let ids = selectedTaskIds
        guard !ids.isEmpty else { return }
        if Self.delete(TaskService.shared.tasks.filter { ids.contains($0.id) }) { selectedTaskIds = [] }
    }

    /// Delete `tasks` — the Delete key, the menu and a row menu on a selection. Asks once, with the
    /// count, for several; skips what the person may not edit. False if they cancelled (ADEV-706).
    @MainActor static func delete(_ tasks: [Task]) -> Bool {
        guard confirmDelete(count: tasks.count) else { return false }
        let targets = reachable(tasks, .delete)
        MacUndoCoordinator.shared.record(MacUndo.deleteStep(
            snapshots: MacUndoCoordinator.shared.deletionSnapshots(for: targets, allTasks: TaskService.shared.tasks)))
        AppActions.perform("Delete tasks") {
            for t in targets { try await TaskService.shared.deleteTask(id: t.id, task: t) }
        }
        return true
    }

    /// Complete the open tasks among `tasks` through the canonical service (repeat rollover
    /// honoured), as one undo step — the toolbar's Complete N and a row menu on a selection.
    @MainActor static func complete(_ tasks: [Task]) {
        let open = reachable(tasks.filter { !$0.completed }, .complete)
        MacUndoCoordinator.shared.record(MacUndo.completeStep(
            previous: Dictionary(uniqueKeysWithValues: open.map { ($0.id, false) }), to: true))
        for t in open {
            AppActions.perform("Complete task") {
                _ = try await TaskService.shared.completeTask(id: t.id, completed: true, task: t)
            }
        }
    }

    private init() {
        registry.register(AppCommand(id: "new-task",
                                     title: NSLocalizedString("tasks.new_task", comment: ""),
                                     subtitle: NSLocalizedString("mac.quick_add", comment: ""),
                                     shortcut: "⌥Space") { [weak self] in
            self?.openQuickAdd()
        })
        // Same action as ⌘R and the toolbar button (0f525a89). It used to fetch only the lists,
        // so the sidebar refreshed while stale tasks stayed on screen.
        registry.register(AppCommand(id: "refresh-lists",
                                     title: NSLocalizedString("mac.refresh", comment: ""),
                                     subtitle: nil, shortcut: "⌘R") { [weak self] in
            _Concurrency.Task { @MainActor in self?.refreshNow() }
        })
    }

    func openPalette() { showPalette = true }

    private func openQuickAdd() {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .astridOpenQuickAdd, object: nil)
    }
}
#endif
