import Foundation

/// Turns what the Share Extension queued in the App Group into tasks. The extension cannot reach
/// the server, so it leaves `SharedTaskData` in `ShareDataManager`; the app drains it on launch, on
/// becoming active, after sign-in and when the network returns (ADEV-1656) — through `TaskService`,
/// like every other create (ASTRID.md rule 1). Both the task and its file are journaled, so a drain
/// needs no connection.
///
/// Lifted out of `AstridApp` so a test can run a queued share into an in-memory core (AITD-542).
@MainActor
final class SharedTaskInbox {
    typealias Upload = @MainActor (_ fileURL: URL, _ fileName: String, _ mimeType: String, _ taskId: String) async throws -> Void

    /// The app's one inbox: its guard is what keeps two drains off the same queue.
    static let shared = SharedTaskInbox(shares: .shared, tasks: .shared)

    private let shares: ShareDataManager
    private let tasks: TaskService
    private let assigneeId: @MainActor () -> String?
    private let upload: Upload

    private var isDraining = false
    /// A drain was asked for while one ran: a share may have arrived after it read the queue.
    private var drainAgain = false

    init(
        shares: ShareDataManager, tasks: TaskService,
        assigneeId: @escaping @MainActor () -> String? = { AuthManager.shared.userId },
        upload: @escaping Upload = { fileURL, fileName, mimeType, taskId in
            try await CommentService.shared.attachSharedFile(
                fileURL, fileName: fileName, mimeType: mimeType, taskId: taskId)
        }
    ) {
        self.shares = shares
        self.tasks = tasks
        self.assigneeId = assigneeId
        self.upload = upload
    }

    /// Creates a task for every waiting share, then clears the ones that made it. A share that
    /// fails stays queued, marked failed with the reason, and the next drain tries it again.
    /// Returns how many were finished.
    @discardableResult
    func drain() async -> Int {
        guard !isDraining else {
            drainAgain = true
            return 0
        }
        isDraining = true
        defer { isDraining = false }

        var finished = 0
        repeat {
            drainAgain = false
            finished += await drainOnce()
        } while drainAgain
        return finished
    }

    private func drainOnce() async -> Int {
        let queued: [SharedTaskItem]
        do {
            queued = try shares.loadPendingTasks()
        } catch {
            AppLog.debug("❌ [SharedTaskInbox] Failed to read shared tasks: \(error)")
            return 0
        }
        guard !queued.isEmpty else { return 0 }
        AppLog.debug("📋 [SharedTaskInbox] Found \(queued.count) shared task(s)")

        // Only one drain runs at a time, so a share already marked creating or uploading was left
        // that way by an app that died.
        var finished = 0
        for item in queued where item.status != .completed {
            guard belongsToWhoeverIsHere(item), isStillWaiting(item) else { continue }
            if await process(item) { finished += 1 }
        }
        try? shares.removeCompletedTasks()
        return finished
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
        return queued.contains { $0.data.id == item.data.id }
    }

    private func process(_ item: SharedTaskItem) async -> Bool {
        let share = item.data
        do {
            let taskId: String
            if let madeBefore = item.taskId ?? taskLeftUnrecorded(by: item)?.id {
                // It may have reached the server since, or been deleted by the person.
                guard let task = try await tasks.currentTask(id: madeBefore) else {
                    if let fileURL = share.fileURL { try? shares.deleteSharedFile(at: fileURL) }
                    try shares.updateTaskStatus(taskId: share.id, status: .completed)
                    return true
                }
                taskId = task.id
            } else {
                taskId = try await create(share)
            }
            // Recorded before the upload: from here on, a retry only attaches the file.
            try shares.updateTaskStatus(taskId: share.id, status: .uploading, createdTaskId: taskId)

            if let fileURL = share.fileURL, let fileName = share.fileName, let mimeType = share.mimeType,
               !isAlreadyAttached(fileURL, by: item) {
                try await upload(fileURL, fileName, mimeType, taskId)
            }
            try shares.updateTaskStatus(taskId: share.id, status: .completed, createdTaskId: taskId)
            return true
        } catch {
            AppLog.debug("❌ [SharedTaskInbox] Failed to process shared task: \(error)")
            try? shares.updateTaskStatus(taskId: share.id, status: .failed, error: error.localizedDescription)
            return false
        }
    }

    private func create(_ share: SharedTaskData) async throws -> String {
        try shares.updateTaskStatus(taskId: share.id, status: .creating)
        return try await tasks.createTask(
            listIds: share.listId.map { [$0] } ?? [],
            title: share.title,
            description: share.description ?? "",
            priority: share.priority,
            whenDate: share.dueDate,  // the share's Due row: a day, all-day (ADEV-962)
            assigneeId: assigneeId()
        ).id
    }

    /// The task an app that died made for this share without living to write its id down. Creating
    /// is a local write, so this is a moment's gap, but a second task is what falling in it costs.
    /// The minute allows for the server's clock, whose time replaces ours once the task is sent.
    private func taskLeftUnrecorded(by item: SharedTaskItem) -> Task? {
        guard item.status == .creating else { return nil }
        let earliest = item.updatedAt.addingTimeInterval(-60)
        return tasks.tasks.first {
            $0.title == item.data.title && $0.description == (item.data.description ?? "")
                && ($0.createdAt ?? .distantPast) >= earliest
        }
    }

    /// Attaching removes the extension's copy, so a retry that finds none has nothing left to send.
    private func isAlreadyAttached(_ fileURL: URL, by item: SharedTaskItem) -> Bool {
        item.taskId != nil && !FileManager.default.fileExists(atPath: fileURL.path)
    }
}
