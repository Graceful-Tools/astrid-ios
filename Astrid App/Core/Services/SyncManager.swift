import AstridCore
import Foundation
import Combine

/// Pull what changed, on request — through astrid-core.
///
/// The sync pass itself is the core's: it sends what is waiting in the journal first, then pulls
/// lists, tasks, comments and projects and merges them with any edit the server has not seen yet
/// (docs/CORE_MIGRATION.md). It also runs on its own, every minute, and the live stream keeps the
/// cache current between passes — so this is only the person-facing half: pull to refresh, the
/// app coming back to the foreground, a sign-in.
@MainActor
class SyncManager: ObservableObject {
    static let shared = SyncManager()

    @Published var isSyncing = false
    @Published var lastSyncDate: Date?
    @Published var hasCompletedInitialSync = false

    /// Whether this account has ever loaded on this device: the core's word, not `lastSyncDate`,
    /// which knows nothing of the core's background passes (ADEV-1326).
    @Published private(set) var hasLoadedOnce = false

    private let lastSyncKey = "last_sync_timestamp"
    private let coreProvider: @MainActor () -> CoreSession
    private var core: CoreSession { coreProvider() }
    /// What a pass does when the server refuses the session.
    private let recheckSession: @MainActor () async -> Void

    private convenience init() {
        self.init(coreProvider: { AppCore.shared.session }, recheckSession: SyncManager.recheckSharedSession)
    }

    /// A sync manager on its own core — for tests. The app uses `shared`.
    convenience init(core: CoreSession, recheckSession: @escaping @MainActor () async -> Void = {}) {
        self.init(coreProvider: { core }, recheckSession: recheckSession)
    }

    private init(coreProvider: @escaping @MainActor () -> CoreSession,
                 recheckSession: @escaping @MainActor () async -> Void) {
        self.coreProvider = coreProvider
        self.recheckSession = recheckSession
        lastSyncDate = UserDefaults.standard.object(forKey: lastSyncKey) as? Date
        // A first guess, so an account that has loaded never flashes "loading"; the core corrects
        // it at once. Builds before ADEV-1326 stamped passes that fetched nothing.
        hasLoadedOnce = lastSyncDate != nil
        _Concurrency.Task { await self.readFirstLoad() }
    }

    // MARK: - The first load

    /// What an empty screen may say (ADEV-1326).
    var firstLoad: FirstLoad {
        .state(hasLoaded: hasLoadedOnce, isSyncing: isSyncing, attempted: hasCompletedInitialSync,
               localOnly: ConnectionModeManager.shared.currentMode == .offlineOnly)
    }

    /// Ask the core again whether anything has loaded. Its background passes keep trying, and one
    /// that finds an account with nothing in it announces no change. If nobody has tried yet, try.
    func recheckFirstLoad() async {
        await readFirstLoad()
        guard !hasLoadedOnce, !hasCompletedInitialSync else { return }
        try? await performFullSync(isUserInitiated: false)
    }

    /// Recheck for as long as an empty screen is waiting on the first load.
    func watchFirstLoad() async {
        while firstLoad != .done {
            guard (try? await _Concurrency.Task.sleep(nanoseconds: 10_000_000_000)) != nil else { return }
            await recheckFirstLoad()
        }
    }

    private func readFirstLoad() async {
        guard let last = try? await core.run(CoreCommand(kind: "outboxStats"), as: CoreLastPass.self) else { return }
        let loaded = last.lastSync != nil
        if hasLoadedOnce != loaded { hasLoadedOnce = loaded }
    }

    // MARK: - Passes

    /// Run a sync pass now.
    ///
    /// - Parameter isUserInitiated: true when a person asked for it (pull to refresh). Such a pass
    ///   WAITS for an in-flight one rather than returning silently — a refresh that landed during
    ///   the background pass used to fetch nothing, with only the spinner to suggest otherwise
    ///   (Task: 3173727d).
    func performFullSync(includeUserTasks: Bool = false, isUserInitiated: Bool = true) async throws {
        switch SyncPassPolicy.admission(isSyncing: isSyncing, isUserInitiated: isUserInitiated) {
        case .start:
            break
        case .skip:
            return
        case .waitForInFlight:
            guard await waitForInFlightPass() else { return }
        }
        guard !isSyncing else { return }
        isSyncing = true
        var ran = true
        defer {
            isSyncing = false
            // Mark as complete even on error, so a first launch offline does not block forever. A
            // pass that never ran settles nothing: the one it waited for is still loading.
            if ran { hasCompletedInitialSync = true }
        }

        let answer: SyncPassAnswer
        do {
            answer = try await core.run(CoreCommand(kind: "sync"), as: SyncPassAnswer.self)
        } catch {
            await passFailed(error)
            return
        }

        ran = !answer.skipped
        await reloadAfterPass()
        await readFirstLoad()
        // Out of reach is an answer, not an error (ADEV-1326): nothing was fetched, so nothing synced.
        guard answer.fetched else {
            AppLog.debug("ℹ️ [SyncManager] Sync pass fetched nothing (skipped: \(answer.skipped))")
            if let failure = answer.failure { await passFailed(failure) }
            return
        }
        guardDataIsolation()

        // Pictures for the people on screen, off the critical path.
        let lists = ListService.shared.lists
        let tasks = TaskService.shared.tasks
        _Concurrency.Task.detached(priority: .utility) {
            await UserImageCache.shared.cacheFromLists(lists)
            await UserImageCache.shared.cacheFromTasks(tasks)
        }
        // The hi-fi board art, in downtime only: it decides for itself whether the network is
        // unmetered and a check is due, and does nothing otherwise (ADEV-127).
        _Concurrency.Task(priority: .background) {
            await EmpathyArtService.shared.prefetchIfIdle()
        }

        let syncTime = Date()
        lastSyncDate = syncTime
        UserDefaults.standard.set(syncTime, forKey: lastSyncKey)
    }

    /// What to do about a pass that fetched nothing, whether the core threw or answered with why.
    /// It answers (ADEV-1329): the rejected session was only looked for among thrown errors, so
    /// nobody was ever asked to sign in again.
    private func passFailed(_ error: Error) async {
        switch SyncPassPolicy.outcome(of: error) {
        case .offline:
            AppLog.debug("ℹ️ [SyncManager] Sync pass skipped: offline")
        case .sessionRejected:
            // Not "offline" (ADEV-250): a rejected session never fetches anything again. Ask
            // /session to confirm; a real rejection sends the person to sign in, and a stray
            // 401 from one endpoint signs no one out.
            AppLog.debug("🔒 [SyncManager] Sync pass refused the session; re-checking it")
            await recheckSession()
        case .failed:
            AppLog.debug("⚠️ [SyncManager] Sync pass failed: \(error)")
        }
    }

    /// The core's own pass or the live stream was refused (ADEV-1336): the same check a pass the
    /// app started makes, so nobody has to pull to refresh to be asked to sign in again.
    func sessionRefusedInBackground() async {
        AppLog.debug("🔒 [SyncManager] The core was refused in the background; re-checking the session")
        await recheckSession()
    }

    /// Ask the server about the session, unless this account never had one: a local-only person
    /// gets a 401 from every pass, and the check would sign them out (e12b5390).
    private static func recheckSharedSession() async {
        let auth = AuthManager.shared
        guard AuthManager.shouldValidateSessionInBackground(userId: auth.userId) else { return }
        await auth.validateSessionInBackground()
    }

    /// Read back everything a pass can move. A user-initiated pass publishes no change event
    /// (the core answers the command instead), so whatever this leaves out stays as it was on
    /// screen until something else happens to re-read it.
    func reloadAfterPass() async {
        await ListService.shared.reload()
        await TaskService.shared.reloadAll()
        // The sidebar's projects too (ADEV-176): the pass syncs the boards, but nothing re-read
        // them after a refresh, so a project made, renamed or merged elsewhere stayed as it was.
        await ProjectService.shared.reload()
    }

    /// Push what is waiting in the journal now, without pulling — to get local changes out at
    /// once without a full refresh.
    func performQuickSync() async throws {
        try await core.run(CoreCommand(kind: "drain"))
        TaskService.shared.refreshOutboxCounts()
    }

    /// Wait for the in-flight pass to finish. False if it outlived the wait.
    private func waitForInFlightPass(timeout: TimeInterval = 15) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while isSyncing, Date() < deadline {
            try? await _Concurrency.Task.sleep(nanoseconds: 100_000_000)
        }
        return !isSyncing
    }

    /// A pull that brought tasks none of which belong to the signed-in person is a server mixing
    /// up accounts, not data to show. Hide it and say so; the next pass decides again.
    private func guardDataIsolation() {
        guard let userId = AuthManager.shared.userId else { return }
        let tasks = TaskService.shared.tasks
        guard !tasks.isEmpty,
              !tasks.contains(where: { $0.creatorId == userId || $0.assigneeId == userId }) else { return }
        AppLog.debug("❌ [SyncManager] \(SyncError.dataIsolationViolation(expectedUserId: userId, receivedTaskCount: tasks.count).localizedDescription)")
        // The rows are in the core's cache, not only on screen: clearing the arrays alone let the
        // next change read them straight back. The core forgets them and the next pass is full.
        _Concurrency.Task { _ = try? await core.run(CoreCommand(kind: "clearCache")) }
        TaskService.shared.clearCache()
        ListService.shared.clearCache()
        hasCompletedInitialSync = false
        hasLoadedOnce = false
    }

    // MARK: - The background pass

    /// Forget when the last pass ran (sign-out). The core resets its own cursor with its cache.
    func resetSyncState() {
        lastSyncDate = nil
        hasCompletedInitialSync = false
        hasLoadedOnce = false
        UserDefaults.standard.removeObject(forKey: lastSyncKey)
        // The per-entity stamps the Swift sync kept; a signed-out device holds none of them.
        for key in ["last_task_sync_timestamp", "last_list_sync_timestamp",
                    "last_comment_sync_timestamp", "last_project_sync_timestamp"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

// MARK: - Sync Errors

enum SyncError: LocalizedError {
    case dataIsolationViolation(expectedUserId: String, receivedTaskCount: Int)
    case unauthorized
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .dataIsolationViolation(let expectedUserId, let receivedTaskCount):
            return "Data isolation violation: Received \(receivedTaskCount) tasks that don't belong to user \(expectedUserId). Please sign out and sign in again."
        case .unauthorized:
            return "Session expired. Please sign in again."
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        }
    }
}
