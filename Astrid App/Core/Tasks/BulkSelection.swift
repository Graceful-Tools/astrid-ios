import AstridCore
import Foundation

/// Bulk edit by extending the selection (ADEV-706, core ADEV-696) — the Apple face of astrid-core's
/// `selection` and `selectionPlan` rules. Holds no rule of its own: it hands the core what is on
/// screen and what each task allows, and words the one line the core's notice describes.
///
/// There is no bulk mode, no toolbar and no new control. The views keep their `Set<String>` of
/// selected ids; this type carries the anchor and focus beside it so Shift ranges have somewhere
/// to start, and resets them whenever something else replaced the selection.
enum BulkSelection {

    /// The selection after `gesture`. `current` is what the view holds now; `ends` the anchor and
    /// focus from the last gesture, trusted only while they still describe `current`.
    static func step(current: Set<String>, ends: TaskSelection, _ gesture: SelectionGesture,
                     displayed: [String], visible: [String]? = nil) -> TaskSelection {
        let start = reconcile(current: current, ends: ends)
        return (try? CoreRules.selection(start, gesture, displayed: displayed, visible: visible))
            ?? fallback(start, gesture, displayed: displayed)
    }

    /// `ends` when it still matches `current`, otherwise a selection rebuilt from `current` alone:
    /// something else (a sidebar switch, the palette, a delete) replaced it since the last gesture.
    static func reconcile(current: Set<String>, ends: TaskSelection) -> TaskSelection {
        if Set(ends.ids) == current { return ends }
        let ids = current.sorted()
        let only = ids.count == 1 ? ids.first : nil
        return TaskSelection(ids: ids, anchor: only, focus: only)
    }

    /// Only if the core could not answer: a plain click still selects one task.
    private static func fallback(_ start: TaskSelection, _ gesture: SelectionGesture,
                                 displayed: [String]) -> TaskSelection {
        switch gesture {
        case .click(let id), .extend(let id), .toggle(let id):
            return TaskSelection(ids: [id], anchor: id, focus: id)
        default:
            return start
        }
    }

    // MARK: acting on the selection

    /// What the core needs to know about one selected task.
    static func target(_ task: Task?, id: String, lists: [TaskList], userId: String?,
                       now: Date = Date()) -> SelectionTarget {
        guard let task else { return SelectionTarget(id: id, found: false) }
        let held = (task.listIds ?? []).compactMap { listId in lists.first { $0.id == listId } }
        // A list this device does not hold reads as editable, as in the core: the server refuses
        // what it must, and nobody is refused here on what the cache cannot see.
        let missing = (task.listIds ?? []).count != held.count
        let canEdit = held.isEmpty || missing
            || held.contains { !ListPermissions.isTaskReadOnly(task, in: $0, userId: userId) }
        let datedAhead = task.dueDateTime.map { $0 > now } ?? false
        return SelectionTarget(id: id, canEdit: canEdit, hasWaitCondition: datedAhead)
    }

    /// The tasks `action` reaches, in the order given, and the line saying what it skipped (nil
    /// when nothing was). One task is never planned: a single edit behaves exactly as before.
    static func reachable(_ tasks: [Task], action: SelectionPlanAction, lists: [TaskList],
                          userId: String?) -> (tasks: [Task], notice: String?) {
        guard tasks.count > 1 else { return (tasks, nil) }
        let targets = tasks.map { target($0, id: $0.id, lists: lists, userId: userId) }
        guard let plan = try? CoreRules.selectionPlan(action, targets: targets) else { return (tasks, nil) }
        let applied = Set(plan.applied)
        return (tasks.filter { applied.contains($0.id) }, plan.notice.map(noticeText))
    }

    /// Whether a row offers Delete (ADEV-1025, D80): only where the core's delete plan over that one
    /// row applies it. If the core cannot answer, the row keeps it and the server refuses what it must.
    static func offersDelete(_ task: Task, lists: [TaskList], userId: String?) -> Bool {
        let row = target(task, id: task.id, lists: lists, userId: userId)
        guard let plan = try? CoreRules.selectionPlan(.delete, targets: [row]) else { return true }
        return plan.applied.contains(task.id)
    }

    /// The one line, in the existing notice surface: how many were skipped and why.
    static func noticeText(_ notice: SelectionPlan.Notice) -> String {
        let reasons = notice.reasons.map { reasonText($0.reason) }.joined(separator: "; ")
        let format = NSLocalizedString(notice.skipped == 1 ? "selection.skipped.one"
                                                           : "selection.skipped.other", comment: "")
        return String(format: format, notice.skipped, reasons)
    }

    static func reasonText(_ reason: SelectionPlan.Reason) -> String {
        switch reason {
        case .cannotEdit: return NSLocalizedString("selection.skip_reason.cannot_edit", comment: "")
        case .needsWaitCondition: return NSLocalizedString("selection.skip_reason.needs_wait_condition", comment: "")
        case .notFound: return NSLocalizedString("selection.skip_reason.not_found", comment: "")
        }
    }

    /// Delete asks once, with the count — only for more than one task.
    static func deleteConfirmation(count: Int) -> (title: String, message: String, confirm: String)? {
        guard count > 1 else { return nil }
        return (String(format: NSLocalizedString("selection.delete.title", comment: ""), count),
                NSLocalizedString("selection.delete.message", comment: ""),
                NSLocalizedString("selection.delete.confirm", comment: ""))
    }
}
