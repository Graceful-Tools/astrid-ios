import AstridCore
import Foundation
import Combine

/// The tasks the views draw, and every way to change one — through astrid-core.
///
/// astrid-core (the shared Rust core the Windows app runs on) is the cache, the write journal
/// (Outbox), the sync pass and the live stream; see docs/CORE_MIGRATION.md. This service is the
/// face the views bind to: it publishes the core's tasks as `[Task]` in the API wire shape the
/// views have always read, turns each call into a core command, and reads back what the core says
/// moved. It decides nothing the core decides — not what a completion does, not how a pull merges
/// with an unsent edit, not when a write goes out.
///
/// Every write is local-first, exactly as before: the core updates its cache and journals the
/// write before answering, so the row changes at once and the server hears about it when it can.
@MainActor
class TaskService: ObservableObject {
    static let shared = TaskService()

    @Published var tasks: [Task] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    /// Writes waiting to reach the server.
    @Published var pendingOperationsCount: Int = 0
    /// Writes the server refused for good (dead-lettered).
    @Published var failedOperationsCount: Int = 0
    @Published var isSyncingPendingOperations = false
    @Published var hasCompletedInitialLoad = false

    private let notificationManager = NotificationManager.shared
    private let badgeManager = BadgeManager.shared
    private var cachedTasks: [String: Task] = [:]
    /// O(1) id → task lookup (mirrors `tasks`). Lets callers avoid an O(n)
    /// `tasks.first(where:)` scan per lookup (e.g. subtask-depth walking).
    var tasksById: [String: Task] { cachedTasks }

    /// Temp ids the views may still hold, and the real ids they became. Learned from the core,
    /// which keeps the authoritative mapping; kept here so a lookup is synchronous.
    private var tempTaskIdMapping: [String: String] = [:]

    /// The core this service reads and writes. The app's is `AppCore.shared.session`; a test hands
    /// in an in-memory one so its writes stay out of the process-wide cache and journal (AITD-534).
    private let coreProvider: @MainActor () -> CoreSession
    private var core: CoreSession { coreProvider() }

    /// Avoids `NSError.description` expansion in logs.
    static func safeErrorSummary(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)(\(nsError.code)): \(nsError.localizedDescription)"
    }

    private convenience init() {
        self.init(coreProvider: { AppCore.shared.session })
    }

    /// A service on its own core — for tests. The app uses `shared`.
    convenience init(core: CoreSession) {
        self.init(coreProvider: { core })
    }

    private init(coreProvider: @escaping @MainActor () -> CoreSession) {
        self.coreProvider = coreProvider
        // The tasks must be in memory before the first frame — offline, this is all there is to
        // show — so this one read waits on the calling thread. It is a cache read: no network.
        do {
            let loaded = try core.runBlocking(CoreCommand.tasks(), as: [Task].self)
            publish(loaded)
        } catch {
            AppLog.debug("❌ [TaskService] Failed to read cached tasks: \(Self.safeErrorSummary(error))")
        }
        hasCompletedInitialLoad = true
        refreshOutboxCounts()
    }

    // MARK: - Temp ids

    /// Real server id for a temporary (offline-created) task id, once it has synced; nil while it
    /// is still only local.
    func mappedRealTaskId(for tempId: String) -> String? {
        tempTaskIdMapping[tempId]
    }

    /// The id to act on: a temp id a view still holds, as the task it became.
    private func resolved(_ id: String) -> String {
        tempTaskIdMapping[id] ?? id
    }

    // MARK: - Reading back what the core says moved

    /// A change from the core: re-read what it names. The core already applied it to its cache —
    /// this only brings the published `[Task]` level with it.
    func coreDidChange(_ change: CoreChange) {
        switch change {
        case .task(let id, let listIds):
            _Concurrency.Task { await self.reload(ids: [id], coreListIds: listIds) }
        case .synced(let taskIds, _) where !taskIds.isEmpty:
            _Concurrency.Task { await self.reload(ids: taskIds) }
        case .delivered(let delivery) where !delivery.undescribed:
            // What a write touched, and only that (AITD-454): the echo of an edit this service
            // already showed costs one read of one task. The counts came with the change.
            guard !delivery.taskIds.isEmpty else { return }
            _Concurrency.Task { await self.reload(ids: delivery.taskIds, refreshingCounts: false) }
        case .synced, .unknown, .delivered:
            _Concurrency.Task { await self.reloadAll() }
        case .needsSync:
            _Concurrency.Task { try? await self.core.run(CoreCommand(kind: "sync")) }
        default:
            break
        }
    }

    /// Re-read the named tasks. One that is no longer in the cache was deleted — here or elsewhere;
    /// a temporary id that became a real one reads as that task.
    ///
    /// `refreshingCounts: false` when the change already carried the journal's counts.
    ///
    /// `coreListIds`: the lists a `task` change named (AITD-666), so a list on screen that none of
    /// them is can skip its read. `nil` for every other reload — those say "any list".
    private func reload(ids: [String], refreshingCounts: Bool = true, coreListIds: [String]? = nil) async {
        let temps = ids.filter { $0.hasPrefix("temp_") }
        let moved = temps.isEmpty
            ? [:] : ((try? await core.run(CoreCommand.resolveIds(temps), as: [String: String].self)) ?? [:])
        // A delivered create names its temporary id and its real one, which resolve to the same.
        var seen = Set<String>()
        let wanted = ids.map { moved[$0] ?? $0 }.filter { seen.insert($0).inserted }
        guard let found = try? await core.run(CoreCommand.tasks(ids: wanted), as: [Task].self) else { return }
        let foundIds = Set(found.map(\.id))

        // The echo of a write this service already showed: nothing to hydrate, sort or publish —
        // on a large account that is the whole task list, twice per write.
        let gone = wanted.filter { !foundIds.contains($0) && cachedTasks[$0] != nil }
        if moved.isEmpty, gone.isEmpty, found.allSatisfy({ cachedTasks[$0.id] == $0 }) {
            if refreshingCounts { refreshOutboxCounts() }
            return
        }

        for (temp, real) in moved { recordTempTaskMapping(tempId: temp, realId: real) }
        let dropped = Set(moved.keys).union(wanted.filter { !foundIds.contains($0) })
        var next = tasks.filter { !dropped.contains($0.id) }
        upsert(found, into: &next)
        let touched = coreListIds.map { coreListIds in
            let ids = Set(wanted)
            return TaskListsTouched.forChange(
                coreListIds: coreListIds, before: wanted.compactMap { cachedTasks[$0] }, after: found,
                hasSubtasks: next.contains { $0.parentTaskId.map(ids.contains) ?? false })
        } ?? .anyList
        publish(next, touching: touched)
        if refreshingCounts { refreshOutboxCounts() }
    }

    /// Read every cached task again: after a sync pass or a delivery that could not say what moved.
    ///
    /// A full read is slow on a large account, and a write shown while it was out is newer than
    /// what it read. When that happens it reads again, rather than publishing the older snapshot
    /// over the newer rows.
    func reloadAll() async {
        let temps = cachedTasks.keys.filter { $0.hasPrefix("temp_") }
        if !temps.isEmpty,
           let moved = try? await core.run(CoreCommand.resolveIds(Array(temps)), as: [String: String].self) {
            for (temp, real) in moved { recordTempTaskMapping(tempId: temp, realId: real) }
        }
        for _ in 0..<3 {
            let startedAt = publishCount
            guard let loaded = try? await core.run(CoreCommand.tasks(), as: [Task].self) else { return }
            if publishCount == startedAt {
                publish(loaded)
                break
            }
        }
        refreshOutboxCounts()
    }

    /// After `tasks` is replaced: which lists that can have moved rows in (AITD-666). Sent once
    /// the new tasks are in place, so a reader sees them.
    let tasksChanged = PassthroughSubject<TaskListsTouched, Never>()

    /// How many times `tasks` has been replaced — what `reloadAll` checks its read against.
    private var publishCount = 0

    /// Records that an offline-created task's temporary id became a real one, and tells the views
    /// that may hold it.
    func recordTempTaskMapping(tempId: String, realId: String) {
        guard tempId.hasPrefix("temp_"), tempId != realId, tempTaskIdMapping[tempId] != realId else { return }
        tempTaskIdMapping[tempId] = realId
        NotificationCenter.default.post(
            name: .taskTempIdResolved, object: nil, userInfo: ["tempId": tempId, "realId": realId])
    }

    private func upsert(_ task: Task, into list: inout [Task]) {
        upsert([task], into: &list)
    }

    /// One index pass, not a linear search per task.
    private func upsert(_ tasks: [Task], into list: inout [Task]) {
        var index = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for task in tasks {
            if let at = index[task.id] {
                list[at] = task
            } else {
                index[task.id] = list.count
                list.append(task)
            }
        }
    }

    /// Publish a new set: joined with the lists they belong to, in the order every list draws
    /// from, and only when something actually changed — reassigning `@Published` re-renders every
    /// observer even for identical content.
    ///
    /// `touching`: which lists the change can have moved rows in — what `tasksChanged` carries to
    /// the list views, so one off screen is not read again (AITD-666).
    private func publish(_ next: [Task], touching: TaskListsTouched = .anyList) {
        let hydrated = TaskListHydration.hydrated(SelfProfileOverride.shared.apply(to: next),
                                                  using: ListService.shared.lists)
        let sorted = hydrated.sorted(by: TaskOrdering.isOrderedBefore)
        guard sorted != tasks else { return }
        publishCount += 1
        tasks = sorted
        cachedTasks = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        tasksChanged.send(touching)
        _Concurrency.Task { await badgeManager.updateBadge(with: sorted) }
        // A card that started waiting on the signed-in person gets a notification (ADEV-793).
        let viewerId = AuthManager.shared.userId
        _Concurrency.Task { await WaitingOnYouNotifier.shared.notify(for: sorted, viewerId: viewerId) }
    }

    /// Join every task with its lists again — the lists changed under them.
    func rejoinLists() {
        publish(tasks)
    }

    /// Show a task the core just answered with, without waiting for its change to come round.
    private func show(_ task: Task) {
        var next = tasks
        upsert(task, into: &next)
        publish(next)
    }

    /// The Outbox's counts, for the "not synced yet" and "failed" indicators.
    /// Counts the core already gave (a delivery carries them), shown without asking again.
    func showOutboxCounts(pending: Int, failed: Int) {
        if pending != pendingOperationsCount { pendingOperationsCount = pending }
        if failed != failedOperationsCount { failedOperationsCount = failed }
    }

    func refreshOutboxCounts() {
        struct Stats: Decodable { let pending: Int; let running: Int; let failed: Int }
        _Concurrency.Task {
            guard let stats = try? await core.run(CoreCommand(kind: "outboxStats"), as: Stats.self) else { return }
            // This runs after every reload, echoes included; `@Published` fires on every
            // assignment, so an unchanged count would still redraw every observer.
            let pending = stats.pending + stats.running
            if pending != pendingOperationsCount { pendingOperationsCount = pending }
            if stats.failed != failedOperationsCount { failedOperationsCount = stats.failed }
        }
    }

    // MARK: - Task Operations

    func fetchTask(id: String, forceRefresh: Bool = false) async throws -> Task {
        if !forceRefresh, let cached = cachedTasks[resolved(id)] {
            return cached
        }
        if forceRefresh {
            try? await core.run(CoreCommand(kind: "sync"))
        }
        guard let task = try await core.run(CoreCommand.tasks(ids: [id]), as: [Task].self).first else {
            throw NSError(domain: "TaskService", code: 404, userInfo: [NSLocalizedDescriptionKey: "Task not found"])
        }
        show(task)
        return task
    }

    /// The task as the core holds it now, a temporary id as the task it became; nil when it is gone.
    /// Asks the core rather than `cachedTasks`, which can trail a create that was just delivered.
    func currentTask(id: String) async throws -> Task? {
        try await core.run(CoreCommand.tasks(ids: [id]), as: [Task].self).first
    }

    /// A task someone asked to open, which may be newer than anything this device has synced
    /// (ADEV-1407): when it is not here, sync once and look again.
    func taskToOpen(id: String) async throws -> Task {
        if let task = try? await fetchTask(id: id) { return task }
        return try await fetchTask(id: id, forceRefresh: true)
    }

    func createTask(
        listIds: [String],
        title: String,
        description: String? = nil,
        priority: Int? = nil,
        whenDate: Date? = nil,     // The date (all-day)
        whenTime: Date? = nil,     // The time (a timed task; nil for all-day)
        assigneeId: String? = nil,
        isPrivate: Bool? = nil,
        repeating: String? = nil,
        repeatingData: CustomRepeatingPattern? = nil,
        parentTaskId: String? = nil,
        statusRole: String? = nil,  // Board state when creating in a board column (task a2c58f53)
        source: SyncSource? = nil,  // Origin tag for provider echo suppression
        presumeCompletedAt: Date? = nil,  // Sync history imports: born completed and backdated
        wait: WaitCondition? = nil  // Born in Waiting: what it waits for (AITD-631)
    ) async throws -> Task {
        // A board that refuses a priority, a date or a private task never gets one (AITD-491).
        let (priority, whenDate, whenTime, isPrivate) = TaskCapabilities.admitted(
            priority: priority, whenDate: whenDate, whenTime: whenTime, isPrivate: isPrivate,
            listIds: listIds, lists: ListService.shared.lists)

        // A time makes it a timed task; a date alone, all-day; neither, no due date.
        let dueDateTime: String?
        let isAllDay: Bool
        if let whenTime {
            dueDateTime = WireDate.dueDateString(from: whenTime)
            isAllDay = false
        } else if let whenDate {
            dueDateTime = WireDate.dueDateString(from: Self.utcStartOfDay(whenDate))
            isAllDay = true
        } else {
            dueDateTime = nil
            isAllDay = false
        }

        var command = CoreCommand.createTask(
            title: title, description: description, listIds: listIds, priority: priority,
            dueDateTime: dueDateTime, isAllDay: isAllDay, assigneeId: assigneeId,
            parentTaskId: parentTaskId, statusRole: statusRole, repeating: repeating,
            repeatingData: repeatingData, isPrivate: isPrivate)
        // A card typed into Waiting is born waiting on something, or the core refuses it with
        // `WAITING_NEEDS_CONDITION` (AITD-631) — run it through `WaitingPromptPresenter`.
        wait?.apply(to: &command)
        var created = try await core.run(command, as: Task.self)
        show(created)
        LocalMutation.note(source: source)

        // A history import is born completed and backdated, so the row never flashes open.
        if let presumeCompletedAt {
            created = try await completeTask(
                id: created.id, completed: true, source: source, completedAt: presumeCompletedAt)
        }
        refreshOutboxCounts()
        return created
    }

    func updateTask(
        taskId: String,
        title: String? = nil,
        description: String? = nil,
        priority: Int? = nil,
        when: Date? = nil,  // DEPRECATED: Use dueDateTime instead
        whenTime: Date? = nil,  // DEPRECATED: Use isAllDay instead
        dueDateTime: Date? = nil,  // The due date/time; `Date.distantPast` clears it
        isAllDay: Bool? = nil,  // All-day task flag
        assigneeId: String? = nil,  // "" unassigns
        repeating: String? = nil,
        repeatingData: CustomRepeatingPattern? = nil,
        repeatFrom: String? = nil,
        timerDuration: Int? = nil,
        lastTimerValue: String? = nil,
        listIds: [String]? = nil,
        task: Task? = nil,  // Kept for callers that pass what they see; the core has the task
        source: SyncSource? = nil,
        parentTaskId: String? = nil,  // Reparent (drag-to-indent → subtask); "" promotes, nil = no change
        // Board status as a state on the task (AWTD-566). Empty string CLEARS it, which is
        // how a card reaches Inbox or Done; nil leaves it untouched.
        statusRole: String? = nil
    ) async throws -> Task {
        var changes = TaskEdit()
        changes.set("title", title)
        changes.set("description", description)
        changes.set("priority", priority)

        // The due date: a new `dueDateTime`, or the legacy `when` / `whenTime` pair. An all-day
        // date is UTC midnight, as every all-day date is stored.
        if let dueDateTime {
            if dueDateTime == Date.distantPast {
                changes.clear("dueDateTime")
            } else {
                let normalized = isAllDay == true ? Self.utcStartOfDay(dueDateTime) : dueDateTime
                changes.set("dueDateTime", WireDate.dueDateString(from: normalized))
            }
            changes.set("isAllDay", isAllDay)
        } else if let when, when == Date.distantPast, let whenTime, whenTime == Date.distantPast {
            changes.clear("dueDateTime")
        } else if let when, when != Date.distantPast {
            if let whenTime, whenTime != Date.distantPast {
                changes.set("dueDateTime", WireDate.dueDateString(from: whenTime))
                changes.set("isAllDay", false)
            } else {
                changes.set("dueDateTime", WireDate.dueDateString(from: Self.utcStartOfDay(when)))
                changes.set("isAllDay", true)
            }
        } else if let whenTime, whenTime != Date.distantPast {
            changes.set("dueDateTime", WireDate.dueDateString(from: whenTime))
            changes.set("isAllDay", false)
        } else if let isAllDay {
            // An isAllDay-only edit still reaches the wire.
            changes.set("isAllDay", isAllDay)
        }

        if let assigneeId {
            assigneeId.isEmpty ? changes.clear("assigneeId") : changes.set("assigneeId", assigneeId)
        }
        changes.set("repeating", repeating)
        changes.set("repeatingData", repeatingData)
        changes.set("repeatFrom", repeatFrom)
        changes.set("timerDuration", timerDuration)
        changes.set("lastTimerValue", lastTimerValue)
        changes.set("listIds", listIds)
        if let parentTaskId {
            parentTaskId.isEmpty ? changes.clear("parentTaskId") : changes.set("parentTaskId", parentTaskId)
        }
        if let statusRole {
            statusRole.isEmpty ? changes.clear("statusRole") : changes.set("statusRole", statusRole)
        }
        return try await apply(changes, to: taskId, source: source)
    }

    /// Everyone assigned to a task, primary first — the whole list, replaced (AITD-491). Only for
    /// a list whose `supports.multipleAssignees` is true; the server refuses a second person
    /// anywhere else. An empty list unassigns. Build the list with `AssigneeSelection.toggling`.
    @discardableResult
    func setAssignees(taskId: String, assigneeIds: [String]) async throws -> Task {
        var changes = TaskEdit()
        changes.set("assigneeIds", assigneeIds)
        return try await apply(changes, to: taskId)
    }

    /// One edit, through the core: its cache and journal first, the server when it can.
    private func apply(_ changes: TaskEdit, to taskId: String, source: SyncSource? = nil) async throws -> Task {
        let updated = try await core.run(
            CoreCommand.updateTask(taskId: resolved(taskId), changes: changes), as: Task.self)
        show(updated)
        LocalMutation.note(source: source)
        refreshOutboxCounts()
        return updated
    }

    /// Apply a priority change to what the views read — RIGHT NOW, with nothing awaited.
    ///
    /// The core answers a write in microseconds, but it still answers after an `await`; a view that
    /// shows a tap before starting the durable write calls this first. It does NOT replace
    /// `updateTask` — the caller still makes that call.
    ///
    /// Returns false only when the task is unknown.
    @discardableResult
    func applyOptimisticPriority(taskId: String, priority: Task.Priority) -> Bool {
        let resolvedId = resolved(taskId)
        guard var task = cachedTasks[resolvedId] else { return false }
        task.priority = priority
        task.updatedAt = Date()
        cachedTasks[resolvedId] = task
        if let index = tasks.firstIndex(where: { $0.id == resolvedId }) {
            tasks[index] = task
        }
        return true
    }

    /// Put a task into what the views read without touching the core. Tests only.
    func adoptForTesting(_ task: Task) {
        var next = tasks
        upsert(task, into: &next)
        tasks = next
        cachedTasks[task.id] = task
    }

    /// An edit given as a whole request — the reminder and privacy edits the detail view makes.
    /// Through the core like every other edit: cache and journal first, server when it can.
    func updateTaskOnServer(taskId: String, updates: UpdateTaskRequest) async throws -> Task {
        try await apply(TaskEdit(request: updates), to: taskId)
    }

    /// A public or featured list's tasks, as the server has them right now — for browsing a list
    /// that is not the reader's, which the cache does not hold. Through the core's `featuredRows`
    /// (AITD-634), which also keeps this account's unsent tasks for the list on screen. Pass the
    /// list when this account does not hold it.
    func fetchFeaturedListTasks(_ listId: String, list: TaskList?) async throws -> [Task] {
        try await core.run(PublicListCommands.featuredRows(listId: listId, list: list),
                           as: PublicListCommands.FeaturedRowsAnswer.self).tasks
    }

    /// Complete (or un-complete) a task — the only correct way to do either.
    ///
    /// What completing does is astrid-core's rule (`repeating::completion`): a repeating task rolls
    /// forward to its next occurrence and stays open; a series at its end stays completed with its
    /// repeat cleared. `task` is the task as the person sees it — pass it from any view that let
    /// them edit the due date or repeat first, because the rollover anchors on those fields.
    func completeTask(
        id: String, completed: Bool, task: Task? = nil, timerDuration: Int? = nil,
        lastTimerValue: String? = nil, source: SyncSource? = nil, completedAt: Date? = nil
    ) async throws -> Task {
        let taskId = resolved(id)
        guard task != nil || cachedTasks[taskId] != nil || !taskId.isEmpty else {
            throw NSError(domain: "TaskService", code: 404, userInfo: [NSLocalizedDescriptionKey: "Task not found"])
        }
        let done = try await core.run(
            CoreCommand.completeTask(
                taskId: taskId, completed: completed, task: task, timerDuration: timerDuration,
                lastTimerValue: lastTimerValue,
                // Through WireDate so the milliseconds survive (AITD-369); the core keeps them.
                completedAt: completedAt.map { WireDate.string(from: $0) },
                source: source?.rawValue),
            as: Task.self)
        show(done)
        LocalMutation.note(source: source)
        refreshOutboxCounts()
        return done
    }

    /// Close a task as "won't do" — or reopen it, with `nil` (AITD-496).
    ///
    /// Not a completion, and deliberately not routed through `completeTask`: a won't-do close is
    /// not an occurrence, so the core's rule closes a repeating task where it stands rather than
    /// rolling it forward (web: `lib/task-update-handler.ts`). Reopening clears the flag and the
    /// reason together. `reason` is one of `ClosedReason.all`; the core refuses anything else.
    @discardableResult
    func setClosedReason(taskId: String, reason: String?) async throws -> Task {
        let closed = try await core.run(
            CoreCommand.setClosedReason(taskId: resolved(taskId), reason: reason), as: Task.self)
        show(closed)
        LocalMutation.note(source: nil)
        refreshOutboxCounts()
        return closed
    }

    /// Put a task in a board column — the move a dragged card or a state chip makes (AITD-461).
    ///
    /// The core decides what that writes (CONTRACTS D45): nothing when the card is already there;
    /// leaving Done un-completes first; Done completes through the completion service, so a
    /// repeating card rolls forward (ASTRID.md rule 2). With `listId` the columns are the board
    /// that list belongs to (a board's drag); without it, the task's own board (its state menu).
    /// Returns the task as it now is, for a view holding a snapshot (AITD-352).
    ///
    /// Into Waiting, the core wants a condition (AITD-631): `wait` carries the prompt's answer, and
    /// a move without one is refused with `WAITING_NEEDS_CONDITION` unless the task already waits
    /// on something. Run such moves through `WaitingPromptPresenter` so the refusal asks.
    @discardableResult
    func moveToBoardColumn(taskId: String, columnId: String, listId: String? = nil,
                           wait: WaitCondition? = nil) async throws -> Task {
        var command = CoreCommand(kind: listId == nil ? "setTaskStatus" : "moveTaskToColumn")
        command.set("taskId", resolved(taskId))
        command.set("columnId", columnId)
        command.set("listId", listId)
        wait?.apply(to: &command)
        let moved = try await core.run(command, as: Task.self)
        show(moved)
        LocalMutation.note()
        refreshOutboxCounts()
        return moved
    }

    /// Drop a card at a slot in a board column (AITD-461): the move, then the card's new place in
    /// the board list's manual order — what iOS's board has always written on a drop. A drop onto
    /// the card's own column still rearranges it.
    @discardableResult
    func dropOnBoard(taskId: String, columnId: String, listId: String, index: Int,
                     wait: WaitCondition? = nil) async throws -> Task {
        var command = CoreCommand(kind: "dropBoardCard")
        command.set("taskId", resolved(taskId))
        command.set("columnId", columnId)
        command.set("listId", listId)
        command.set("index", index)
        wait?.apply(to: &command)
        struct Dropped: Decodable { let task: Task; let list: TaskList }
        let dropped = try await core.run(command, as: Dropped.self)
        show(dropped.task)
        ListService.shared.adopt(dropped.list)
        LocalMutation.note()
        refreshOutboxCounts()
        return dropped.task
    }

    func updateTaskLists(taskId: String, listIds: [String]) async throws -> Task {
        try await updateTask(taskId: taskId, listIds: listIds)
    }

    func deleteTask(id: String, task: Task? = nil) async throws {
        let resolvedId = resolved(id)

        // Any open detail view for this task must close (deletes can also arrive from external
        // sync, not just the view's own delete button).
        NotificationCenter.default.post(
            name: .astridTaskDeleted, object: nil,
            userInfo: ["taskId": id, "resolvedTaskId": resolvedId])
        // Providers that mirror tasks elsewhere note the twin before the task goes: the server
        // cascades its link rows away with it. Not Google — its pass is the core's, and the
        // core's `deleteTask` records the twin itself (AITD-463).
        await GitHubSyncService.shared.noteTaskDeleted(taskId: resolvedId)
        await AppleRemindersService.shared.noteTaskDeleted(taskId: resolvedId)

        try await core.run(CoreCommand(kind: "deleteTask", taskId: resolvedId))
        var next = tasks
        next.removeAll { $0.id == resolvedId }
        publish(next)
        LocalMutation.note()

        await notificationManager.cancelNotification(for: resolvedId)
        refreshOutboxCounts()
    }

    func copyTask(
        id: String,
        targetListId: String?,
        includeComments: Bool = false,
        preserveDueDate: Bool = false,
        preserveAssignee: Bool = false
    ) async throws -> Task {
        let originalTask = try await fetchTask(id: id)

        // "My Tasks (only)" is no list at all; otherwise the chosen list.
        let listIds: [String] = (targetListId?.isEmpty == false) ? [targetListId!] : []

        // Copied to a list it arrives unassigned; to My Tasks (only) it is the copier's, so it
        // shows up there.
        let copyAssigneeId: String? = listIds.isEmpty ? AuthManager.shared.userId : nil

        let copiedTask = try await createTask(
            listIds: listIds,
            title: originalTask.title,
            description: originalTask.description,
            priority: originalTask.priority.rawValue,
            whenDate: preserveDueDate ? (originalTask.isAllDay ? originalTask.dueDateTime : nil) : nil,
            whenTime: preserveDueDate ? (!originalTask.isAllDay ? originalTask.dueDateTime : nil) : nil,
            assigneeId: copyAssigneeId,
            isPrivate: originalTask.isPrivate,
            repeating: originalTask.repeating?.rawValue
        )

        if includeComments {
            do {
                let comments = try await CommentService.shared.fetchComments(taskId: id)
                for draft in CommentAttachmentBatch.copyDrafts(of: comments) {
                    // A secure file belongs to one comment, so the copy's file is a fresh upload
                    // of the same bytes, staged and sent through the Outbox like a picked one
                    // (AITD-586).
                    var send: CopiedCommentDraft? = draft
                    var fileId: String?
                    if let file = draft.file {
                        if let data = await AttachmentService.shared.fileData(for: file) {
                            fileId = AttachmentService.shared.saveLocallyAndUploadAsync(
                                fileData: data, fileName: file.name, mimeType: file.mimeType,
                                taskId: copiedTask.id)
                        } else {
                            AppLog.debug("⚠️ [TaskService] Could not fetch attachment \(file.id) for the copy")
                            send = draft.withoutFile
                        }
                    }
                    guard let send else { continue }
                    _ = try? await CommentService.shared.createComment(
                        taskId: copiedTask.id, content: send.content, type: send.type,
                        fileId: fileId, authorId: send.authorId)
                }
            } catch {
                AppLog.debug("⚠️ [TaskService] Failed to fetch comments for copying: \(Self.safeErrorSummary(error))")
            }
        }
        return copiedTask
    }

    // MARK: - Filtering

    func getTasksForList(_ listId: String) -> [Task] {
        tasks.filter { task in
            task.listIds?.contains(listId) == true || task.lists?.contains(where: { $0.id == listId }) == true
        }
    }

    // MARK: - Delivery

    /// Send what is waiting now rather than at the delivery loop's next turn — pull to refresh,
    /// the network coming back.
    func syncPendingOperations() async throws {
        guard !isSyncingPendingOperations else { return }
        isSyncingPendingOperations = true
        defer { isSyncingPendingOperations = false }
        try await core.run(CoreCommand(kind: "drain"))
        refreshOutboxCounts()
    }

    /// Give writes the server refused another go. The core dead-letters only what the server
    /// refused for good, so this sends them again rather than resetting a counter.
    func retryFailedOperations() async {
        try? await syncPendingOperations()
    }

    // MARK: - Cache

    /// Clear what the views read (sign-out; the core wipes its own cache there too).
    func clearCache() {
        tasks = []
        cachedTasks = [:]
        tempTaskIdMapping = [:]
        pendingOperationsCount = 0
        failedOperationsCount = 0
    }

    /// All-day dates are UTC midnight of the chosen day.
    private static func utcStartOfDay(_ date: Date) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.startOfDay(for: date)
    }
}

extension Notification.Name {
    /// Posted by TaskService.deleteTask so open detail views can close.
    static let astridTaskDeleted = Notification.Name("astridTaskDeleted")
}
