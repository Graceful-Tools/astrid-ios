import AstridCore
import Foundation
import Observation

/// Selecting several tasks by touch on iPhone and iPad (ADEV-750, the touch half of ADEV-706).
///
/// The system's two-finger pan needs `List(selection:)`, whose edit mode shows drag handles and
/// stops a tap from opening the row. So a **long press** selects the row, with no menu in between
/// (ADEV-1327), and from then on each tap adds or removes a task until the selection is empty.
/// With nothing selected a tap opens the task as before. While something is selected the quick add
/// bar gives way to `TouchSelectionBar`, which acts on all of it. The selection rule itself is
/// astrid-core's, through `BulkSelection`.
///
/// One object, not a value in `@State` (ADEV-1646). SwiftUI can answer a late read, such as an
/// alert's second dismissal, with the value it last drew. Changing one field of that copy wrote the
/// whole of it back, and the selection a Delete had just cleared came back with it.
@Observable final class TouchSelection {
    private(set) var ids: Set<String> = []
    private var ends = TaskSelection()

    var isActive: Bool { !ids.isEmpty }

    /// What a tap on a row did.
    enum TapResult: Equatable {
        /// Nothing is selected: the row opens, as it always has.
        case open
        /// The tap added the task to the selection or took it out.
        case toggled
    }

    /// A long press. A task already selected stays selected.
    func select(_ id: String, displayed: [String]) {
        guard !ids.contains(id) else { return }
        apply(BulkSelection.step(current: ids, ends: ends, .toggle(id: id), displayed: displayed))
    }

    func tap(_ id: String, displayed: [String]) -> TapResult {
        guard isActive else { return .open }
        apply(BulkSelection.step(current: ids, ends: ends, .toggle(id: id), displayed: displayed))
        return .toggled
    }

    /// The long press turned into a drag: a row that was only selected by picking it up is not a
    /// selection.
    func dropped(_ id: String) {
        if ids == [id] { clear() }
    }

    func clear() {
        ids = []
        ends = TaskSelection()
        pendingDelete = []
    }

    /// Drop tasks that are no longer on screen (completed away, deleted, another list).
    func prune(displayed: [String]) {
        let kept = ids.intersection(displayed)
        guard kept != ids else { return }
        ids = kept
        ends = BulkSelection.reconcile(current: kept, ends: TaskSelection())
    }

    private func apply(_ next: TaskSelection) {
        ids = Set(next.ids)
        ends = next
    }

    /// The selected tasks, in the order shown.
    func tasks(in rows: [Task]) -> [Task] {
        rows.filter { ids.contains($0.id) }
    }

    /// What a surface shows as the bar acts on it (ADEV-1439): each task once, in the order shown,
    /// and the cached task rather than the copy drawn. A project's rows carry only the chips to draw
    /// as their lists, and sorted by List one task can be in two sections.
    static func rows(shown: [Task], held: [String: Task]) -> [Task] {
        var seen = Set<String>()
        return shown.compactMap { seen.insert($0.id).inserted ? held[$0.id] ?? $0 : nil }
    }

    // MARK: delete — always asked first: the bar's button is one tap away from the rows

    /// The tasks a Delete is asking about, until it is confirmed or cancelled.
    var pendingDelete: [Task] = []

    func askToDelete(rows: [Task]) {
        pendingDelete = tasks(in: rows)
    }

    @MainActor func confirmDelete() {
        Self.delete(pendingDelete)
        clear()
    }

    static func deleteTitle(count: Int) -> String {
        BulkSelection.deleteConfirmation(count: count)?.title
            ?? NSLocalizedString("tasks.delete_confirm", comment: "")
    }

    static func countLabel(_ count: Int) -> String {
        String(format: NSLocalizedString("selection.touch.count", comment: ""), count)
    }
}

// MARK: acting on the selection — the shared skip rule, then the canonical service

extension TouchSelection {
    /// Complete (or reopen) every selected task the person may edit; the ones skipped are named in
    /// the banner.
    @MainActor static func complete(_ tasks: [Task], completed: Bool = true) {
        for task in reachable(tasks, completed ? .complete : .reopen) where task.completed != completed {
            AppActions.toggleCompleted(task)
        }
    }

    /// Delete every selected task the person may edit. The caller has already asked once.
    @MainActor static func delete(_ tasks: [Task]) {
        for task in reachable(tasks, .delete) {
            AppActions.perform("Delete task") {
                _ = try await TaskService.shared.deleteTask(id: task.id, task: task)
            }
        }
    }

    @MainActor static func setPriority(_ priority: Task.Priority, on tasks: [Task]) {
        for task in reachable(tasks, .setPriority) where task.priority != priority {
            TaskService.shared.applyOptimisticPriority(taskId: task.id, priority: priority)
            AppActions.perform("Set priority") {
                _ = try await TaskService.shared.updateTask(taskId: task.id, priority: priority.rawValue, task: task)
            }
        }
    }

    @MainActor static func setAssignee(_ assigneeId: String?, on tasks: [Task]) {
        for task in reachable(tasks, .setAssignee) {
            AppActions.perform("Update task") {
                _ = try await TaskService.shared.updateTask(taskId: task.id, assigneeId: assigneeId ?? "", task: task)
            }
        }
    }

    /// The same pick on each task: a timed task keeps its own time (`DueEditor.choose`), and
    /// clearing the date ends a repeat, as in the details.
    @MainActor static func setDue(_ pick: DueEditor.Pick, on tasks: [Task]) {
        for task in reachable(tasks, .setDueDate) {
            guard let choice = DueEditor.choose(pick, date: task.dueDateTime, isAllDay: task.isAllDay) else { continue }
            AppActions.perform("Update task") {
                if let date = choice.date {
                    _ = try await TaskService.shared.updateTask(
                        taskId: task.id, dueDateTime: date, isAllDay: choice.isAllDay, task: task)
                } else {
                    _ = try await TaskService.shared.updateTask(
                        taskId: task.id, dueDateTime: .distantPast, repeating: "never", task: task)
                }
            }
        }
    }

    @MainActor static func setLists(shared: [String], chosen: [String], on tasks: [Task]) {
        let adds = !Set(chosen).subtracting(shared).isEmpty
        for task in reachable(tasks, adds ? .addToList : .removeFromList) {
            let next = BulkQuickSet.listIds(of: task.listIds ?? [], shared: shared, chosen: chosen)
            guard next != task.listIds ?? [] else { continue }
            AppActions.perform("Update task") {
                _ = try await TaskService.shared.updateTaskLists(taskId: task.id, listIds: next)
            }
        }
    }

    /// The board's own move for each task. A task with nothing to wait on is skipped from Waiting,
    /// as on the Mac's board.
    @MainActor static func move(_ tasks: [Task], toColumn columnId: String) {
        for task in reachable(tasks, .moveToColumn(waiting: columnId == "waiting", namesCondition: false)) {
            AppActions.perform("Move task") {
                _ = try await TaskService.shared.moveToBoardColumn(taskId: task.id, columnId: columnId)
                await TaskStatusOptions.shared.refresh(task.id)
            }
        }
    }

    @MainActor private static func reachable(_ tasks: [Task], _ action: SelectionPlanAction) -> [Task] {
        let answer = BulkSelection.reachable(tasks, action: action, lists: ListService.shared.lists,
                                             userId: AuthManager.shared.userId)
        if let notice = answer.notice { AppErrorCenter.shared.show(notice) }
        return answer.tasks
    }
}
