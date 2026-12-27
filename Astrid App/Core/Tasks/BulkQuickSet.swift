import Foundation

/// What a selection of tasks holds in common, for the quick set that edits them all at once
/// (ADEV-1327): each field shows the value every task shares, or says they differ.
struct BulkQuickSet: Equatable {
    /// nil: the tasks have different priorities.
    let priority: Task.Priority?
    let assigneeId: String?
    let assigneeDiffers: Bool
    let due: Date?
    let isAllDay: Bool
    let dueDiffers: Bool
    /// The lists every one of the tasks is on.
    let listIds: [String]
    /// The tasks are in the same board column.
    let sharesStatus: Bool
    let allCompleted: Bool

    init(_ tasks: [Task]) {
        let first = tasks.first
        func shared<Value: Equatable>(_ value: (Task) -> Value) -> Bool {
            tasks.allSatisfy { other in first.map { value($0) == value(other) } ?? true }
        }
        priority = shared(\.priority) ? first?.priority : nil
        assigneeDiffers = !shared(\.assigneeId)
        assigneeId = assigneeDiffers ? nil : first?.assigneeId
        dueDiffers = !(shared(\.dueDateTime) && (first?.dueDateTime == nil || shared(\.isAllDay)))
        due = dueDiffers ? nil : first?.dueDateTime
        isAllDay = due == nil ? true : first?.isAllDay ?? true
        listIds = (first?.listIds ?? []).filter { id in tasks.allSatisfy { $0.listIds?.contains(id) == true } }
        sharesStatus = shared(\.statusRole) && shared(\.completed)
        allCompleted = !tasks.isEmpty && tasks.allSatisfy(\.completed)
    }

    /// One task's lists after the shared ones changed from `shared` to `chosen`. A list only some
    /// of the tasks are on was never offered as chosen, so it stays.
    static func listIds(of current: [String], shared: [String], chosen: [String]) -> [String] {
        let removed = Set(shared).subtracting(chosen)
        let kept = current.filter { !removed.contains($0) }
        return kept + chosen.filter { !kept.contains($0) }
    }

    /// The one project every task is in, whose columns the quick set can offer; nil otherwise.
    static func sharedProjectId(_ tasks: [Task], lists: [TaskList]) -> String? {
        let projects = tasks.map { task in
            Set(lists.filter { task.listIds?.contains($0.id) == true }.compactMap(\.projectId))
        }
        guard let first = projects.first, first.count == 1, projects.allSatisfy({ $0 == first }) else { return nil }
        return first.first
    }
}
