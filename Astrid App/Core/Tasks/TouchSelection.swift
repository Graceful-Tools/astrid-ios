import AstridCore
import Foundation

/// Selecting several tasks by touch on iPhone and iPad (ADEV-750, the touch half of ADEV-706).
///
/// The system's two-finger pan needs `List(selection:)`, whose edit mode replaces swipe-to-delete
/// with delete circles, shows drag handles and stops a tap from opening the row. So, as Jon chose:
/// **Select** sits in the row's existing long-press menu, and from then on each tap adds or
/// removes a task until the selection is empty. With nothing selected a tap opens the task as
/// before. No new control; the selection rule itself is astrid-core's, through `BulkSelection`.
struct TouchSelection: Equatable {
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

    /// "Select" from the long-press menu.
    mutating func select(_ id: String, displayed: [String]) {
        guard !ids.contains(id) else { return }
        apply(BulkSelection.step(current: ids, ends: ends, .toggle(id: id), displayed: displayed))
    }

    mutating func tap(_ id: String, displayed: [String]) -> TapResult {
        guard isActive else { return .open }
        apply(BulkSelection.step(current: ids, ends: ends, .toggle(id: id), displayed: displayed))
        return .toggled
    }

    mutating func clear() {
        ids = []
        ends = TaskSelection()
    }

    /// Drop tasks that are no longer on screen (completed away, deleted, another list).
    mutating func prune(displayed: [String]) {
        let kept = ids.intersection(displayed)
        guard kept != ids else { return }
        ids = kept
        ends = BulkSelection.reconcile(current: kept, ends: TaskSelection())
    }

    private mutating func apply(_ next: TaskSelection) {
        ids = Set(next.ids)
        ends = next
    }

    // MARK: the long-press menu

    enum MenuItem: Equatable, Hashable {
        case select
        case complete(count: Int)
        case delete(count: Int)
        case deselectAll

        var title: String {
            switch self {
            case .select:
                return NSLocalizedString("selection.touch.select", comment: "")
            case .complete(let count):
                return String(format: NSLocalizedString("selection.touch.complete", comment: ""), count)
            case .delete(let count):
                return String(format: NSLocalizedString("selection.touch.delete", comment: ""), count)
            case .deselectAll:
                return NSLocalizedString("selection.touch.deselect_all", comment: "")
            }
        }

        var systemImage: String {
            switch self {
            case .select: return "checkmark.circle"
            case .complete: return "checkmark.square"
            case .delete: return "trash"
            case .deselectAll: return "xmark.circle"
            }
        }

        var isDestructive: Bool {
            if case .delete = self { return true }
            return false
        }
    }

    /// The selection items for a row's long-press menu: Select on a row that is not selected, the
    /// actions on the whole selection on one that is.
    func menu(for id: String) -> [MenuItem] {
        guard ids.contains(id) else { return [.select] }
        return [.complete(count: ids.count), .delete(count: ids.count), .deselectAll]
    }

    /// The selected tasks, in the order shown.
    func tasks(in rows: [Task]) -> [Task] {
        rows.filter { ids.contains($0.id) }
    }
}

// MARK: acting on the selection — the shared skip rule, then the canonical service

extension TouchSelection {
    /// Complete every selected task the person may edit; the ones skipped are named in the banner.
    @MainActor static func complete(_ tasks: [Task]) {
        for task in reachable(tasks, .complete) where !task.completed {
            AppActions.perform("Complete task") {
                _ = try await TaskService.shared.completeTask(id: task.id, completed: true, task: task)
            }
        }
    }

    /// Delete every selected task the person may edit. The caller has already asked once, with
    /// the count (`BulkSelection.deleteConfirmation`).
    @MainActor static func delete(_ tasks: [Task]) {
        for task in reachable(tasks, .delete) {
            AppActions.perform("Delete task") {
                _ = try await TaskService.shared.deleteTask(id: task.id, task: task)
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
