import Foundation

/// Turns what the Share Extension queued in the App Group into tasks. The extension cannot reach
/// the server, so it leaves `SharedTaskData` in `ShareDataManager`; the app drains it on launch and
/// on foreground — through `TaskService`, like every other create (ASTRID.md rule 1).
///
/// Lifted out of `AstridApp` so a test can run a queued share into an in-memory core (AITD-542).
@MainActor
struct SharedTaskInbox {
    typealias Upload = (_ fileURL: URL, _ fileName: String, _ mimeType: String, _ taskId: String) async throws -> Void

    let shares: ShareDataManager
    let tasks: TaskService
    var assigneeId: () -> String? = { AuthManager.shared.userId }
    var upload: Upload = { fileURL, fileName, mimeType, taskId in
        _ = try await AttachmentService.shared.uploadSharedFile(
            fileURL: fileURL, fileName: fileName, mimeType: mimeType, taskId: taskId)
    }

    /// Creates a task for every pending share, then clears the ones that made it. A share that
    /// fails stays queued, marked failed with the reason. Returns how many became tasks.
    @discardableResult
    func drain() async -> Int {
        let pending: [SharedTaskItem]
        do {
            pending = try shares.loadPendingTasks()
        } catch {
            AppLog.debug("❌ [SharedTaskInbox] Failed to read shared tasks: \(error)")
            return 0
        }
        guard !pending.isEmpty else { return 0 }
        AppLog.debug("📋 [SharedTaskInbox] Found \(pending.count) pending shared task(s)")

        var created = 0
        for item in pending where item.status == .pending {
            guard belongsToWhoeverIsHere(item), isStillWaiting(item) else { continue }
            if await process(item.data) { created += 1 }
        }
        try? shares.removeCompletedTasks()
        return created
    }

    /// Not a share somebody else left behind, as a sign-out cut short would (ADEV-1655). One with no
    /// owner came from an older build or a signed-out app; one from before this person had an
    /// account is theirs, because signing in to somebody else's clears the queue.
    private func belongsToWhoeverIsHere(_ item: SharedTaskItem) -> Bool {
        guard let owner = item.ownerId, !owner.hasPrefix(AuthManager.localUserIdPrefix) else { return true }
        return owner == assigneeId()
    }

    /// Signing out while an earlier share uploads empties the queue this loop is walking.
    private func isStillWaiting(_ item: SharedTaskItem) -> Bool {
        let queued = (try? shares.loadPendingTasks()) ?? []
        return queued.contains { $0.data.id == item.data.id && $0.status == .pending }
    }

    private func process(_ share: SharedTaskData) async -> Bool {
        do {
            try shares.updateTaskStatus(taskId: share.id, status: .creating)
            let task = try await tasks.createTask(
                listIds: share.listId.map { [$0] } ?? [],
                title: share.title,
                description: share.description ?? "",
                priority: share.priority,
                whenDate: share.dueDate,  // the share's Due row: a day, all-day (ADEV-962)
                assigneeId: assigneeId()
            )
            if let fileURL = share.fileURL, let fileName = share.fileName, let mimeType = share.mimeType {
                try shares.updateTaskStatus(taskId: share.id, status: .uploading, createdTaskId: task.id)
                try await upload(fileURL, fileName, mimeType, task.id)
            }
            try shares.updateTaskStatus(taskId: share.id, status: .completed, createdTaskId: task.id)
            return true
        } catch {
            AppLog.debug("❌ [SharedTaskInbox] Failed to process shared task: \(error)")
            try? shares.updateTaskStatus(taskId: share.id, status: .failed, error: error.localizedDescription)
            return false
        }
    }
}
