//  AppCore.swift
//  The app's one astrid-core session: the cache, the Outbox, sync and the live stream.
//
//  Everything the data layer does — reading tasks and lists, writing them, delivering the writes,
//  pulling what changed, listening to the live stream — happens in astrid-core, the shared Rust
//  core the Windows app runs on (docs/CORE_MIGRATION.md). This file starts it once, hands it the
//  Keychain, and passes on what it says moved to the services the views bind to.

import AstridCore
import Combine
import Foundation

@MainActor
final class AppCore: ObservableObject {
    static let shared = AppCore()

    /// The running core. Started on first use, so every service reaches the same one.
    ///
    /// Replaced only by `restart()`, when the person points the app at another server
    /// (ADEV-118); services read it through this property each time rather than keeping one.
    nonisolated var session: CoreSession { current.value { fatalError("AppCore session read before start") } }

    private let current = ResolvedValueCache<CoreSession>()

    private let relay = ChangeRelay()

    /// The session the core started with, and so connected with at launch (ADEV-1676).
    private let sessionAtStart: String?

    private init() {
        // Before the core starts and sends the saved session anywhere: if the server changed
        // while the app was not running, that session belongs to the old one (ADEV-122).
        let serverChanged = Self.wipeSignInIfServerChanged()
        sessionAtStart = try? KeychainService.shared.getSessionCookie()
        let session = Self.makeSession()
        #if DEBUG
        UITestProject.seed(session)
        UITestProjectPeople.seed(session)
        #endif
        current.replace(with: session)
        session.subscribe(relay)
        // The one answer to the network coming back: writes that waited for it go now, delivery
        // wakes, and the live stream starts over rather than waiting out a backoff chosen offline.
        // iOS also reports a path that only changed its details; that one keeps its stream (ADEV-1676).
        networkObserver = NotificationCenter.default.addObserver(
            forName: .networkDidBecomeAvailable, object: nil, queue: .main
        ) { note in
            let broken = note.userInfo?[NetworkMonitor.brokeConnectionsKey] as? Bool ?? true
            _Concurrency.Task { @MainActor in
                AppCore.shared.tellCore([broken ? .reconnect : .sendWaiting])
            }
        }
        if serverChanged {
            // The rest of a sign-out (caches, preferences, the services' memory) needs the app up.
            _Concurrency.Task { @MainActor in try? await AuthManager.shared.signOut() }
        }
        if !Self.isRunningUnitTests {
            _Concurrency.Task { @MainActor in ServerSwitcher.shared.watchManagedConfiguration() }
        }
        // The first launch after the move: carry Core Data's cache and the Swift Outbox's unsent
        // task and list writes over before anything reads the cache.
        if Self.runsUpgrade(unitTesting: Self.isRunningUnitTests, uiTesting: UITestSession.isUITesting) {
            CoreUpgrade.runIfNeeded(session)
            GoogleLedgerUpgrade.start(session)
        }
    }

    /// The server changed while the app was not running (device management pushed a new one, or
    /// the debug server moved): drop the saved session and the cache before the core can send
    /// that session to the new server or show the old one's data. Test runs bring their own.
    private static func wipeSignInIfServerChanged() -> Bool {
        guard !isRunningUnitTests, !UITestSession.isUITesting,
              SessionServerGuard.serverChanged(current: Constants.API.baseURL, defaults: .standard)
        else { return false }
        AppLog.debug("🔁 [AppCore] server changed since the last run; signing out of the previous one")
        let keychain = KeychainService.shared
        try? keychain.deleteSessionCookie()
        keychain.deleteOAuthClientSecret()
        try? keychain.deleteOAuthAccessToken()
        try? FileManager.default.removeItem(at: cacheURL)
        return true
    }

    /// A core for `Constants.API.baseURL`, on this run's cache.
    private static func makeSession() -> CoreSession {
        let testing = isRunningUnitTests
        let cachePath = Self.cachePath(unitTesting: testing, uiTesting: UITestSession.isUITesting)
        do {
            return try CoreSession(
                // A unit-test run gets a throwaway cache and no background loops, so no test can
                // reach the network or someone's real data. A UI-test run gets a scratch file.
                cachePath: cachePath,
                baseURL: Constants.API.baseURL,
                platform: platform,
                // The brand's scheme and hand-off client, so a white-label build's browser sign-in
                // comes back to it rather than to Astrid (AITD-616).
                urlScheme: Brand.urlScheme,
                handoffClientId: DesktopHandoff.clientId,
                // The build on every core request, as the URLSession calls state it (ADEV-937).
                appVersion: AnalyticsPlatformHeader.appVersion,
                credentials: CoreCredentials(),
                background: !testing)
        } catch {
            // The cache could not be opened — a corrupt file, a full disk. Starting over is better
            // than a data layer that is not there: the server has everything but unsent writes.
            AppLog.debug("❌ [AppCore] could not open the cache (\(error)); starting a fresh one")
            try? FileManager.default.removeItem(atPath: cachePath)
            return try! CoreSession(
                cachePath: cachePath, baseURL: Constants.API.baseURL,
                platform: platform, urlScheme: Brand.urlScheme, handoffClientId: DesktopHandoff.clientId,
                appVersion: AnalyticsPlatformHeader.appVersion,
                credentials: CoreCredentials(), background: !testing)
        }
    }

    /// Start over against the server `Constants.API.baseURL` now names (ADEV-118).
    ///
    /// The core takes its server once, at start, so a switch needs a new one. The old core's
    /// cache and journal are wiped first (its `signOut`), so nothing the previous server sent,
    /// and no write meant for it, reaches the next one. Signed out by then: `ServerSwitcher`
    /// signs out before calling this.
    func restart() async {
        let old = session
        _ = try? await old.run(CoreCommand(kind: "signOut"))
        old.stop()
        let fresh = Self.makeSession()
        current.replace(with: fresh)
        fresh.subscribe(relay)
    }

    /// Which cache a run opens (AITD-448).
    ///
    /// **A UI-test run never opens the user's.** UI tests share the shipping bundle id, so
    /// `cacheURL` is the user's own cache — journal included. Core Data and the Swift Outbox each
    /// gave a `-uiTesting` run a throwaway store; when the data layer moved here that isolation
    /// was left behind, and the offline Mac UI suite's list creates waited in the real journal
    /// until the user's signed-in app delivered them to the user's account. A scratch FILE rather
    /// than `:memory:`, because a UI-test run keeps the core's background loops running.
    nonisolated static func cachePath(unitTesting: Bool, uiTesting: Bool) -> String {
        if unitTesting { return ":memory:" }
        if uiTesting { return uiTestCacheURL.path }
        return cacheURL.path
    }

    /// The upgrade seeds from Core Data — a throwaway store under test — and then records that it
    /// is done in the REAL UserDefaults, which would mark the user's own upgrade finished.
    nonisolated static func runsUpgrade(unitTesting: Bool, uiTesting: Bool) -> Bool {
        !unitTesting && !uiTesting
    }

    /// One scratch cache per UI-test process, in the temp directory: every service reaches the
    /// same one, and nothing a run writes outlives it. Attachments land in `attachments/` beside it.
    ///
    /// A run that names its cache (`-uiTestCacheName`) gets the same file on every launch, so a
    /// write queued in one launch is still in the journal for the next (AITD-528).
    nonisolated static let uiTestCacheURL: URL = uiTestCacheURL(
        named: UITestSession.cacheName(arguments: ProcessInfo.processInfo.arguments))

    nonisolated static func uiTestCacheURL(named name: String?) -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstridCore-uitest-\(name ?? UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("cache.sqlite")
    }

    /// Where the cache lives: Application Support, beside nothing else, so deleting the folder is a
    /// complete reset. Attachments the core downloads go in `attachments/` next to it.
    nonisolated static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AstridCore", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("cache.sqlite")
    }

    static var platform: CorePlatform {
        #if os(macOS)
        return .mac
        #else
        return .ios
        #endif
    }

    nonisolated static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            && !UITestSession.isUITesting
    }

    /// The services a change can concern.
    enum Audience: CaseIterable, Hashable {
        case lists, tasks, comments, chat, projects, members, goalSignals, notifications
    }

    /// Which services a change concerns (AITD-454).
    ///
    /// Every change used to go to all six, and a delivered task edit — announced as "something
    /// moved" — made every one of them re-read everything it held. Now a change goes only where it
    /// can matter. What the core cannot describe (`.unknown`, an undescribed delivery, an empty
    /// `.synced`) still reaches everyone, which is what every change did before.
    nonisolated static func audiences(for change: CoreChange) -> Set<Audience> {
        switch change {
        case .task, .needsSync:
            return [.tasks]
        case .list:
            return [.lists, .members]
        case .comments:
            return [.comments]
        case .chat, .chatComputer:
            return [.chat]
        case .agentTyping:
            return [.comments, .chat]
        case .settings:
            return [.lists]
        case .synced(let taskIds, let listIds):
            if taskIds.isEmpty && listIds.isEmpty { return Set(Audience.allCases) }
            // The boards ride on every pass: their sync reports no ids.
            var audiences: Set<Audience> = [.projects]
            if !taskIds.isEmpty { audiences.insert(.tasks) }
            if !listIds.isEmpty { audiences.formUnion([.lists, .members]) }
            return audiences
        case .delivered(let delivery):
            if delivery.undescribed { return Set(Audience.allCases) }
            var audiences: Set<Audience> = []
            if !delivery.taskIds.isEmpty { audiences.insert(.tasks) }
            if !delivery.listIds.isEmpty { audiences.formUnion([.lists, .members, .projects]) }
            if !delivery.commentTaskIds.isEmpty { audiences.insert(.comments) }
            if !delivery.channelIds.isEmpty { audiences.insert(.chat) }
            return audiences
        case .taskGoalSignals:
            return [.goalSignals]
        case .unknown:
            return Set(Audience.allCases)
        case .notifications:
            return [.notifications]
        case .remindersDue, .stream, .streamResumed, .sessionRefused:
            return []
        }
    }

    /// Where a change goes: the services it concerns, each reading back what it holds.
    fileprivate func route(_ change: CoreChange) {
        let audiences = Self.audiences(for: change)
        if audiences.contains(.lists) { ListService.shared.coreDidChange(change) }
        if audiences.contains(.tasks) { TaskService.shared.coreDidChange(change) }
        if audiences.contains(.comments) { CommentService.shared.coreDidChange(change) }
        if audiences.contains(.chat) { ChatService.shared.coreDidChange(change) }
        if audiences.contains(.projects) { ProjectService.shared.coreDidChange(change) }
        if audiences.contains(.members) { ListMemberService.shared.coreDidChange(change) }
        // Somebody on a list through its project moves with the project.
        if !audiences.isDisjoint(with: [.members, .projects]) { ProjectPeopleService.shared.coreDidChange(change) }
        if audiences.contains(.goalSignals) { GoalSignalsService.shared.coreDidChange(change) }
        if audiences.contains(.notifications) { NotificationsModel.shared.coreDidChange(change) }
        switch change {
        case .delivered(let delivery) where !delivery.undescribed:
            // The journal's counts came with the change: one answer for every badge, rather than
            // each service asking the core for the same numbers.
            let pending = delivery.pending + delivery.running
            TaskService.shared.showOutboxCounts(pending: pending, failed: delivery.failed)
            CommentService.shared.showOutboxCounts(pending: pending, failed: delivery.failed)
            ChatService.shared.showOutboxCounts(pending: pending, failed: delivery.failed)
            ListMemberService.shared.showOutboxCounts(pending: pending, failed: delivery.failed)
        case .settings:
            // Another device changed a setting, or the deployment its feature flags: the stream
            // says that something moved, not what.
            _Concurrency.Task {
                await UserSettingsService.shared.fetchSettings()
                await MyTasksPreferencesService.shared.fetchPreferences()
                await FeatureFlagService.shared.refreshIfStale(force: true)
            }
        case .needsSync:
            // An external provider reported changes (a GitHub webhook): wake the mirrors.
            NotificationCenter.default.post(name: .externalSyncRefresh, object: nil)
        case .sessionRefused:
            _Concurrency.Task { await SyncManager.shared.sessionRefusedInBackground() }
        case .stream(let live, let paused):
            streamState = live ? .live : paused ? .paused : .down
            if live {
                // What happened while the stream was down reached no one: one pass catches up.
                _Concurrency.Task { _ = try? await session.run(CoreCommand(kind: "sync")) }
                // And the inbox: what was read elsewhere comes off this device's lock screen.
                _Concurrency.Task { await NotificationsModel.shared.load() }
                ChatService.shared.streamDidReconnect()
            } else {
                // Nobody will say a reply finished while nothing is listening.
                ChatService.shared.streamDidDrop()
                CommentService.shared.typingAgent = [:]
            }
        case .streamResumed(let readEverything) where readEverything:
            // Away for longer than the server keeps changes. The pass above brings tasks and lists;
            // threads and chats are in no pass (ADEV-1676).
            CommentService.shared.rereadFromServer()
            ChatService.shared.rereadFromServer()
        default:
            break
        }
    }

    /// The core's live stream — what a chat panel's fallback poll waits on.
    enum StreamState: Equatable {
        case live
        /// Not connected, and trying.
        case down
        /// Closed because nobody is using the app (ADEV-1676). It opens by itself on the next use.
        case paused
    }

    @Published private(set) var streamState = StreamState.down

    /// Send what is waiting in the core's journal now, rather than at its delivery loop's next turn.
    func drainJournal() async {
        _ = try? await session.run(CoreCommand(kind: "drain"))
    }

    private var networkObserver: NSObjectProtocol?

    /// The device is back online: send what waited for the network, and restart the stream.
    func networkRestored() {
        tellCore([.reconnect])
    }

    /// A sign-in was confirmed: send what waited for it, and connect as the new session if it is
    /// one. At launch it is the session the core has already connected with (ADEV-1676).
    func signInConfirmed() {
        let now = try? KeychainService.shared.getSessionCookie()
        tellCore([SignInConnection.needsReconnect(sessionAtStart: sessionAtStart, sessionNow: now)
            ? .reconnect : .sendWaiting])
    }

    private var telling: _Concurrency.Task<Void, Never>?

    /// Tell the core these things, in this order and after whatever it is being told already:
    /// "shown" overtaking "hidden" would close the connection of an app in use.
    func tellCore(_ steps: [LiveConnectionStep]) {
        let before = telling
        telling = _Concurrency.Task {
            await before?.value
            for step in steps {
                if step == .sendWaiting {
                    // Delivers over the network, and the next report must not wait for that.
                    _Concurrency.Task { await drainJournal() }
                } else {
                    _ = try? await session.run(Self.command(for: step))
                }
            }
        }
    }

    nonisolated static func command(for step: LiveConnectionStep) -> CoreCommand {
        switch step {
        case .reconnect: return CoreCommand(kind: "networkRestored")
        case .sendWaiting: return CoreCommand(kind: "drain")
        case .report(let activity):
            return CoreCommand(kind: "reportActivity", ["activity": .value(activity.rawValue)])
        }
    }
}

/// Hears the core's changes on its threads and hands them to the main actor.
private final class ChangeRelay: CoreChangeListener, @unchecked Sendable {
    func onChange(changeJson: String) {
        let change = CoreChange(json: changeJson)
        _Concurrency.Task { @MainActor in AppCore.shared.route(change) }
    }
}

/// The core's credentials, kept where the app has always kept them.
///
/// The session cookie is the Keychain item `KeychainService` owns, so a person signed in before the
/// app spoke through the core stays signed in, and the Swift sign-in and session renewal (Sign in
/// with Apple, passkeys, `mobile-session`) keep writing the credential the core reads on every
/// request. Anything else the core stores goes in a Keychain item of its own.
final class CoreCredentials: CoreCredentialStore, @unchecked Sendable {
    private static let sessionCookieKey = "astrid.session-cookie"

    func get(key: String) -> String? {
        if key == Self.sessionCookieKey {
            return try? KeychainService.shared.getSessionCookie()
        }
        return try? KeychainService.shared.getValue(forKey: "core." + key)
    }

    func set(key: String, value: String) -> Bool {
        do {
            if key == Self.sessionCookieKey {
                try KeychainService.shared.saveSessionCookie(value)
            } else {
                try KeychainService.shared.setValue(value, forKey: "core." + key)
            }
            return true
        } catch {
            return false
        }
    }

    func delete(key: String) -> Bool {
        if key == Self.sessionCookieKey {
            try? KeychainService.shared.deleteSessionCookie()
        } else {
            try? KeychainService.shared.deleteValue(forKey: "core." + key)
        }
        // Deleting what is not there is still a delete.
        return true
    }
}

/// How the core's write journal is doing — the Settings screen's readout.
struct JournalStats: Decodable, Equatable {
    struct DeadLetter: Decodable, Hashable {
        let kind: String
        let error: String?
    }

    let pending: Int
    let running: Int
    let completed: Int
    let failed: Int
    /// The newest few refused writes and why.
    let deadLetters: [DeadLetter]

    /// No write refused. Pending and running are transient and fine.
    var isHealthy: Bool { failed == 0 }

    @MainActor
    static func load() async -> JournalStats? {
        try? await AppCore.shared.session.run(CoreCommand(kind: "outboxStats"), as: JournalStats.self)
    }

    /// Give every refused write another go.
    @MainActor
    static func retryDropped() async {
        _ = try? await AppCore.shared.session.run(CoreCommand(kind: "retryDeadLetters"))
    }
}
