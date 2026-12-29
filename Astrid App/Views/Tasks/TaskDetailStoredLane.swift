//  TaskDetailStoredLane.swift
//  Task details keeps its own copy of the task, so a lane the server chose never reached its
//  project state row: a future date or a blocker moves a board task to Waiting (ADEV-1445), and the
//  chips went on showing the old lane until the details were reopened.

import SwiftUI

/// The board lane `TaskService` holds for a task. `lane` is nil in Inbox; a task the store does not
/// hold has no `StoredLane` at all, so it is never mistaken for one in Inbox.
struct StoredLane: Equatable {
    let lane: String?

    /// `realId` is the server's id for a task opened under its temporary one.
    static func of(taskId: String, realId: String?, in tasks: [Task]) -> StoredLane? {
        tasks.first { $0.id == taskId || $0.id == realId }.map { StoredLane(lane: $0.statusRole) }
    }

    /// The open copy with the stored lane, everything else as it is on screen; nil when it already
    /// has that lane.
    func applied(to task: Task) -> Task? {
        guard task.statusRole != lane else { return nil }
        var updated = task
        updated.statusRole = lane
        return updated
    }
}

extension View {
    /// Take the lane the store moves this task to. Only a change is taken, so opening details never
    /// swaps a fresh lane for an older cached one.
    func followsStoredLane(_ task: Binding<Task>, in service: TaskService) -> some View {
        let id = task.wrappedValue.id
        let stored = StoredLane.of(taskId: id, realId: service.mappedRealTaskId(for: id), in: service.tasks)
        return onChange(of: stored) { _, stored in
            if let updated = stored?.applied(to: task.wrappedValue) { task.wrappedValue = updated }
        }
    }
}
