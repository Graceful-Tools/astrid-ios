//  AuthManagerSessionTests.swift
//  `AuthManager.signOut`, `checkAuthentication` and the background session check, run for real
//  (AITD-535). Until now nothing called `signOut` under test: `UserDataIsolationTests` performed
//  the clearing by hand and then checked it, so a step dropped from the real sign-out never failed.
//
//  Every piece of state the manager touches is a scratch copy — its own keychain service, defaults
//  suite, cookie jar, journal file and in-memory core — so the host app's session is never wiped.

import AstridCore
import XCTest
@testable import Astrid_App

/// Records what sign-out removed, in order.
private final class FakeNotificationStore: LocalNotificationStore {
    private(set) var cleared: [String] = []
    func removeAllPendingNotificationRequests() { cleared.append("pending") }
    func removeAllDeliveredNotifications() { cleared.append("delivered") }
}

@MainActor
final class AuthManagerSessionTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var keychain: KeychainService!
    private var cookies: HTTPCookieStorage!
    private var journalURL: URL!
    private var core: CoreSession!
    private var connected = true
    private var container: URL!
    private var shares: ShareDataManager!
    private var notifications: FakeNotificationStore!
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() async throws {
        StubURLProtocol.reset()
        suiteName = "AuthManagerSessionTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        keychain = KeychainService(service: "cc.astrid.tests.\(UUID().uuidString)")
        cookies = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: suiteName)
        journalURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auth-outbox-\(UUID().uuidString).json")
        core = try CoreSearchFixture.session(seeding: [])
        connected = true
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("auth-shares-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        shares = ShareDataManager(containerURL: container)
        notifications = FakeNotificationStore()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: container)
        TimerBackgroundManager.shared.clearTimerState()
        CommentService.shared.clearCache()
        ChatService.shared.clearCache()
        try? keychain.deleteSessionCookie()
        keychain.deleteOAuthClientSecret()
        try? keychain.deleteOAuthAccessToken()
        for cookie in cookies.cookies ?? [] { cookies.deleteCookie(cookie) }
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: journalURL)
        StubURLProtocol.reset()
    }

    private func manager() -> AuthManager {
        AuthManager(apiClient: AstridAPIClient(session: StubURLProtocol.session()), keychainService: keychain,
                    defaults: defaults, cookieStorage: cookies, journalFileURL: journalURL,
                    isConnected: { [unowned self] in self.connected }, core: { [unowned self] in self.core },
                    shares: shares, notifications: notifications)
    }

    private func cookie(domain: String, name: String) throws -> HTTPCookie {
        try XCTUnwrap(HTTPCookie(properties: [.domain: domain, .path: "/", .name: name, .value: "v"]))
    }

    private func cacheServerUser(_ id: String = "usr_1") {
        defaults.set(id, forKey: Constants.UserDefaults.userId)
        defaults.set("ada@example.com", forKey: Constants.UserDefaults.userEmail)
        defaults.set("Ada", forKey: Constants.UserDefaults.userName)
    }

    nonisolated private static func sessionJSON(id: String = "usr_1", name: String = "Ada Lovelace") -> StubURLProtocol.Answer {
        .json(#"{"user":{"id":"\#(id)","email":"ada@example.com","name":"\#(name)"}}"#)
    }

    private func unsentWrites() async throws -> Int {
        let stats = try await core.run(CoreCommand(kind: "outboxStats"), as: JournalStats.self)
        return stats.pending + stats.running + stats.failed
    }

    // MARK: - signOut

    func testSignOutClearsEveryStoreTheDepartingUserLeft_AITD535() async throws {
        try keychain.saveSessionCookie("__Secure-next-auth.session-token=abc")
        keychain.saveOAuthClientSecret("secret")
        try keychain.saveOAuthAccessToken("token")
        cacheServerUser()
        defaults.set(true, forKey: "reminderPushEnabled")
        defaults.set(["t1": "1"], forKey: "githubTaskLinkCache")
        defaults.set(t0, forKey: "githubLastFullPull:link-1")
        defaults.set("kept", forKey: "unrelatedDeviceSetting")
        cookies.setCookie(try cookie(domain: ".\(Brand.host)", name: "brand"))
        cookies.setCookie(try cookie(domain: "example.com", name: "other"))
        try Data("[]".utf8).write(to: journalURL)
        let queued = OutboxEntry(
            id: "a", kind: "createTask",
            payload: try JSONEncoder().encode(CreateTaskOutboxPayload(title: "Offline", listIds: ["l1"], tempId: "temp_a")),
            clientRequestId: "crid-a", dependsOn: [], status: .pending, attempts: 0,
            nextAttemptAt: t0, lastError: nil, createdAt: t0, updatedAt: t0)
        let scratchJournal = FileManager.default.temporaryDirectory
            .appendingPathComponent("auth-import-\(UUID().uuidString).json")
        try OutboxStore(fileURL: scratchJournal).save([queued])
        _ = CoreUpgrade.importJournal(core, fileURL: scratchJournal)
        let queuedBefore = try await unsentWrites()
        XCTAssertEqual(queuedBefore, 1, "precondition: the departing user has a write in the core's journal")

        let auth = manager()
        auth.isAuthenticated = true
        auth.currentUser = User(id: "usr_1", email: "ada@example.com", name: "Ada", image: nil)
        try await auth.signOut()

        let sent = StubURLProtocol.requests.map { "\($0.method ?? "") \($0.path ?? "")" }
        XCTAssertEqual(sent, ["DELETE /api/v1/auth/signout"])
        XCTAssertThrowsError(try keychain.getSessionCookie(), "the session cookie is gone")
        XCTAssertNil(keychain.getOAuthClientSecret())
        XCTAssertThrowsError(try keychain.getOAuthAccessToken())
        for key in [Constants.UserDefaults.userId, Constants.UserDefaults.userEmail, Constants.UserDefaults.userName,
                    "reminderPushEnabled", "githubTaskLinkCache", "githubLastFullPull:link-1"] {
            XCTAssertNil(defaults.object(forKey: key), "\(key) belongs to the departing user")
        }
        XCTAssertEqual(defaults.string(forKey: "unrelatedDeviceSetting"), "kept", "only per-user keys go")
        XCTAssertEqual(cookies.cookies?.map(\.name), ["other"], "brand cookies go, other sites' stay")
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalURL.path), "a leftover outbox.json goes")
        let queuedAfter = try await unsentWrites()
        XCTAssertEqual(queuedAfter, 0, "the core's journal is wiped, so the next session cannot replay it")
        XCTAssertFalse(auth.isAuthenticated)
        XCTAssertNil(auth.currentUser)
        XCTAssertFalse(auth.isLoading)
    }

    func testTheDeviceIsForgottenWhileTheSessionStillWorks_ADEV1745() async throws {
        try keychain.saveSessionCookie("session=abc")
        cacheServerUser()
        var hadSession = false
        var requestsBefore = -1
        let auth = AuthManager(apiClient: AstridAPIClient(session: StubURLProtocol.session()), keychainService: keychain,
                               defaults: defaults, cookieStorage: cookies, journalFileURL: journalURL,
                               isConnected: { true }, core: { [unowned self] in self.core },
                               shares: shares, notifications: notifications, forgetPushDevice: { [keychain] in
            hadSession = (try? keychain?.getSessionCookie()) != nil
            requestsBefore = StubURLProtocol.requests.count
        })
        try await auth.signOut()
        XCTAssertTrue(hadSession, "the server takes it from nobody else")
        XCTAssertEqual(requestsBefore, 0, "before the session is revoked")
    }

    func testSignOutStillClearsLocallyWhenTheServerCannotBeReached_AITD535() async throws {
        StubURLProtocol.respond = { _ in .failure(URLError(.notConnectedToInternet)) }
        try keychain.saveSessionCookie("session=abc")
        cacheServerUser()

        let auth = manager()
        auth.isAuthenticated = true
        try await auth.signOut()

        XCTAssertThrowsError(try keychain.getSessionCookie())
        XCTAssertNil(defaults.string(forKey: Constants.UserDefaults.userId))
        XCTAssertFalse(auth.isAuthenticated)
    }

    // MARK: - checkAuthentication

    func testACachedUserWithACookieIsSignedInOfflineWithoutAskingTheServer_AITD535() async throws {
        connected = false
        try keychain.saveSessionCookie("session=abc")
        cacheServerUser()

        let auth = manager()
        await auth.checkAuthentication()

        XCTAssertTrue(auth.isAuthenticated, "offline first: the cached user is signed in at once")
        XCTAssertFalse(auth.isCheckingAuth)
        XCTAssertEqual(auth.currentUser?.id, "usr_1")
        XCTAssertEqual(auth.currentUser?.name, "Ada")
        await auth.validateSessionInBackground()
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "no network, so no validation is attempted")
        XCTAssertTrue(auth.isAuthenticated, "and no network does not sign anyone out")
    }

    func testACachedUserWhoseCookieIsGoneIsSignedOutAndTheCacheCleared_AITD535() async throws {
        cacheServerUser()

        let auth = manager()
        await auth.checkAuthentication()

        XCTAssertFalse(auth.isAuthenticated)
        XCTAssertNil(auth.currentUser)
        XCTAssertNil(defaults.string(forKey: Constants.UserDefaults.userId), "the stale user is cleared")
        XCTAssertNil(defaults.string(forKey: Constants.UserDefaults.userEmail))
    }

    func testACookieWithNoCachedUserIsValidatedAndTheUserCached_AITD535() async throws {
        StubURLProtocol.respond = { _ in Self.sessionJSON() }
        try keychain.saveSessionCookie("session=abc")

        let auth = manager()
        await auth.checkAuthentication()

        XCTAssertEqual(StubURLProtocol.requests.map(\.path), ["/api/v1/auth/mobile-session"])
        XCTAssertTrue(auth.isAuthenticated)
        XCTAssertEqual(auth.currentUser?.id, "usr_1")
        XCTAssertEqual(defaults.string(forKey: Constants.UserDefaults.userId), "usr_1")
        XCTAssertEqual(defaults.string(forKey: Constants.UserDefaults.userName), "Ada Lovelace")
    }

    func testNoCookieAndNoCachedUserIsSignedOutWithoutARequest_AITD535() async throws {
        let auth = manager()
        await auth.checkAuthentication()

        XCTAssertFalse(auth.isAuthenticated)
        XCTAssertFalse(auth.isCheckingAuth)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: - Background validation

    func testASessionTheServerRejectsSignsTheUserOut_AITD535() async throws {
        StubURLProtocol.respond = { _ in .json(#"{"error":"Unauthorized"}"#, status: 401) }
        try keychain.saveSessionCookie("session=abc")
        cacheServerUser()
        let auth = manager()
        auth.isAuthenticated = true

        await auth.validateSessionInBackground()

        XCTAssertFalse(auth.isAuthenticated, "a 401 is the server saying the session is over")
        XCTAssertThrowsError(try keychain.getSessionCookie())
        XCTAssertNil(defaults.string(forKey: Constants.UserDefaults.userId))
    }

    /// Ada, signed in, with a write that has not gone; then the server rejects her session.
    private func adaExpiresWithAnUnsentWrite() async throws -> AuthManager {
        try keychain.saveSessionCookie("session=ada")
        cacheServerUser()
        connected = false
        let auth = manager()
        await auth.checkAuthentication()
        try await core.run(CoreCommand(kind: "createTask", ["title": .value("Ada's, unsent")]))
        defaults.set(true, forKey: "reminderPushEnabled")

        connected = true
        StubURLProtocol.respond = { _ in .json(#"{"error":"Unauthorized"}"#, status: 401) }
        await auth.validateSessionInBackground()
        XCTAssertFalse(auth.isAuthenticated, "precondition: the session is over")
        let waiting = try await unsentWrites()
        XCTAssertEqual(waiting, 1, "precondition: an expired session keeps the unsent write")
        return auth
    }

    func testSomeoneElseSigningInAfterA401FindsNothingOfTheLastPersons_ADEV1260() async throws {
        let auth = try await adaExpiresWithAnUnsentWrite()

        StubURLProtocol.respond = { _ in Self.sessionJSON(id: "usr_2", name: "Bob") }
        try await auth.signUpPasswordless(email: "bob@example.com", name: "Bob")

        XCTAssertTrue(auth.isAuthenticated)
        XCTAssertEqual(auth.currentUser?.id, "usr_2")
        XCTAssertEqual(defaults.string(forKey: Constants.UserDefaults.userId), "usr_2")
        let waiting = try await unsentWrites()
        XCTAssertEqual(waiting, 0, "Ada's write must not go out as Bob")
        let tasks = try await core.run(CoreCommand(kind: "tasks"), as: [Task].self)
        XCTAssertTrue(tasks.isEmpty, "nor may Bob see her tasks")
        XCTAssertNil(defaults.object(forKey: "reminderPushEnabled"), "her preferences go too")
    }

    func testTheSamePersonSigningBackInAfterA401KeepsTheirUnsentWrite_ADEV1260() async throws {
        let auth = try await adaExpiresWithAnUnsentWrite()

        StubURLProtocol.respond = { _ in Self.sessionJSON() }
        try await auth.signUpPasswordless(email: "ada@example.com", name: "Ada")

        XCTAssertEqual(auth.currentUser?.id, "usr_1")
        let waiting = try await unsentWrites()
        XCTAssertEqual(waiting, 1)
        XCTAssertNotNil(defaults.object(forKey: "reminderPushEnabled"))
    }

    // MARK: - What the last person left on the device (ADEV-1655)

    /// A photo Ada shared, a timer on her task, and her comments and chat in memory.
    private func adaLeavesThingsBehind() throws -> URL {
        let photo = container.appendingPathComponent("shared_files/ada.jpg")
        try Data("photo".utf8).write(to: photo)
        try shares.saveSharedTask(SharedTaskData(title: "Ada's photo", fileURL: photo,
                                                 fileName: "ada.jpg", mimeType: "image/jpeg"))
        TimerBackgroundManager.shared.saveTimerState(taskId: "t1", taskTitle: "Ada's task", durationSeconds: 600,
                                                     remainingSeconds: 300, isPaused: false)
        CommentService.shared.typingAgent["t1"] = "Ada's agent"
        ChatService.shared.channelForList["l1"] = "ada-channel"
        return photo
    }

    private func assertNothingOfAdasIsLeft(_ photo: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try shares.loadPendingTasks().count, 0, "her share would become Bob's task", file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path), "nor may her photo stay", file: file, line: line)
        XCTAssertNil(TimerBackgroundManager.shared.loadTimerState(), file: file, line: line)
        XCTAssertEqual(notifications.cleared, ["pending", "delivered"], "either shows a task's title", file: file, line: line)
        XCTAssertTrue(CommentService.shared.typingAgent.isEmpty, file: file, line: line)
        XCTAssertTrue(ChatService.shared.channelForList.isEmpty, file: file, line: line)
    }

    func testADEV1655_signingOutLeavesNoSharesTimerNotificationsOrCommentMemory() async throws {
        let auth = manager()
        auth.isAuthenticated = true
        auth.currentUser = User(id: "usr_1", email: "ada@example.com", name: "Ada", image: nil)
        XCTAssertEqual(shares.ownerId, "usr_1", "the extension knows whose share it is")
        let photo = try adaLeavesThingsBehind()

        try await auth.signOut()

        try assertNothingOfAdasIsLeft(photo)
        XCTAssertNil(shares.ownerId)
    }

    func testADEV1655_someoneElseSigningInAfterA401GetsNoneOfThemEither() async throws {
        let auth = try await adaExpiresWithAnUnsentWrite()
        let photo = try adaLeavesThingsBehind()
        XCTAssertEqual(notifications.cleared, [], "an expired session alone clears nothing")

        StubURLProtocol.respond = { _ in Self.sessionJSON(id: "usr_2", name: "Bob") }
        try await auth.signUpPasswordless(email: "bob@example.com", name: "Bob")

        try assertNothingOfAdasIsLeft(photo)
        XCTAssertEqual(shares.ownerId, "usr_2", "what is shared from here on is Bob's")
    }

    func testADEV1655_theSamePersonSigningBackInKeepsTheirShare() async throws {
        let auth = try await adaExpiresWithAnUnsentWrite()
        _ = try adaLeavesThingsBehind()

        StubURLProtocol.respond = { _ in Self.sessionJSON() }
        try await auth.signUpPasswordless(email: "ada@example.com", name: "Ada")

        XCTAssertEqual(try shares.loadPendingTasks().map(\.ownerId), ["usr_1"], "shared while expired, still hers")
        XCTAssertNotNil(TimerBackgroundManager.shared.loadTimerState())
    }

    func testAServerErrorKeepsTheUserSignedIn_AITD535() async throws {
        StubURLProtocol.respond = { _ in .json(#"{"error":"boom"}"#, status: 500) }
        try keychain.saveSessionCookie("session=abc")
        cacheServerUser()
        let auth = manager()
        auth.isAuthenticated = true

        await auth.validateSessionInBackground()

        XCTAssertTrue(auth.isAuthenticated, "a 500 says nothing about the session")
        XCTAssertNoThrow(try keychain.getSessionCookie())
        XCTAssertEqual(defaults.string(forKey: Constants.UserDefaults.userId), "usr_1")
    }

    func testAValidatedSessionRefreshesTheCachedUser_AITD535() async throws {
        StubURLProtocol.respond = { _ in Self.sessionJSON(name: "Ada Byron") }
        try keychain.saveSessionCookie("session=abc")
        cacheServerUser()
        let auth = manager()
        auth.isAuthenticated = true

        await auth.validateSessionInBackground()

        XCTAssertEqual(auth.currentUser?.name, "Ada Byron")
        XCTAssertEqual(defaults.string(forKey: Constants.UserDefaults.userName), "Ada Byron")
    }
}
