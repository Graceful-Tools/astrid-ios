//  PushRegistrationTests.swift
//  ADEV-1745: this device registers for Apple's pushes, is forgotten at sign-out, and a question
//  makes one alert: the server's push where it is delivered, the local notification elsewhere.

import XCTest
@testable import Astrid_App

@MainActor
final class PushRegistrationTests: XCTestCase {
    private struct Refused: Error {}

    /// What the system and the server were asked, and how they answer.
    private final class Recorder {
        var registered = 0
        var unregistered = 0
        var authorized = true
        var sent: [PushDeviceRequest] = []
        var forgotten: [String] = []
        var delivers: Bool? = true
        var refuses = false
        /// What happens while the server is being told.
        var whileSending: @MainActor () async -> Void = {}
        var forgetTakes: TimeInterval = 0
    }

    private let suiteName = "PushRegistrationTests.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let recorder = Recorder()
    private var clock = Date(timeIntervalSince1970: 1_796_040_000)
    private let bytes = Data([0x0a, 0xff, 0x10])

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func registration(patience: TimeInterval = 3) -> PushRegistration {
        let recorder = recorder
        return PushRegistration(defaults: defaults, actions: .init(
            register: { recorder.registered += 1 },
            unregister: { recorder.unregistered += 1 },
            isAuthorized: { recorder.authorized },
            send: { request in
                recorder.sent.append(request)
                await recorder.whileSending()
                if recorder.refuses { throw Refused() }
                return PushDeviceResponse(delivers: recorder.delivers)
            },
            forget: { token in
                recorder.forgotten.append(token)
                try await _Concurrency.Task.sleep(for: .seconds(recorder.forgetTakes))
            }), patience: patience, now: { [unowned self] in self.clock })
    }

    // MARK: - Registering

    func testADEV1745_aSignedInPersonWhoAllowsNotificationsIsRegistered() async {
        let push = registration()
        await push.signedIn(as: "u1")
        XCTAssertEqual(recorder.registered, 1)

        await push.received(token: bytes)
        XCTAssertEqual(recorder.sent, [PushDeviceRequest(token: "0aff10", environment: "sandbox", platform: "ios",
                                                         bundleId: Bundle.main.bundleIdentifier ?? "")])
        XCTAssertEqual(recorder.sent.first?.clearsNotifications, true)
        XCTAssertTrue(push.delivers(to: "u1"))
        XCTAssertFalse(push.delivers(to: "u2"), "another person on this device")
    }

    func testADEV1745_nobodyElseRegisters() async {
        let push = registration()
        await push.signedIn(as: nil)
        await push.signedIn(as: "\(AuthManager.localUserIdPrefix)1")
        await push.received(token: bytes)
        XCTAssertEqual(recorder.registered, 0)
        XCTAssertTrue(recorder.sent.isEmpty, "an account that lives on this device has no server")

        recorder.authorized = false
        await push.signedIn(as: "u1")
        XCTAssertEqual(recorder.registered, 0, "it never asks for permission itself")
        recorder.authorized = true
        await push.refresh()
        XCTAssertEqual(recorder.registered, 1, "given later, it registers then")
    }

    func testADEV1745_comingToTheFrontAsksTheServerAgainOnlyAfterAWhile() async {
        let push = registration()
        await push.signedIn(as: "u1")
        await push.received(token: bytes)
        await push.refresh()
        XCTAssertEqual(recorder.registered, 1)
        clock += PushRegistration.confirmEvery + 1
        await push.refresh()
        XCTAssertEqual(recorder.registered, 2)
    }

    // MARK: - Who tells them

    func testADEV1745_untilTheServerSaysItDeliversTheLocalNotificationStays() async {
        let push = registration()
        await push.signedIn(as: "u1")
        recorder.delivers = nil
        await push.received(token: bytes)
        XCTAssertFalse(push.delivers(to: "u1"), "a server that does not say")
        recorder.delivers = false
        await push.received(token: bytes)
        XCTAssertFalse(push.delivers(to: "u1"), "no key set up")
        recorder.delivers = true
        await push.received(token: bytes)
        XCTAssertTrue(push.delivers(to: "u1"))

        recorder.refuses = true
        await push.received(token: bytes)
        XCTAssertTrue(push.delivers(to: "u1"), "offline: the server still has this token")
        await push.received(token: Data([1]))
        XCTAssertFalse(push.delivers(to: "u1"), "a new token it was never given")
    }

    func testADEV1745_aDeviceThatCannotRegisterKeepsItsLocalNotification() async {
        let push = registration()
        await push.signedIn(as: "u1")
        await push.received(token: bytes)
        push.failed(Refused())
        XCTAssertFalse(push.delivers(to: "u1"))
    }

    // MARK: - Signing out

    func testADEV1745_signingOutForgetsThisDevice() async {
        let push = registration()
        await push.signedIn(as: "u1")
        await push.received(token: bytes)
        await push.signOut()
        XCTAssertEqual(recorder.forgotten, ["0aff10"])
        XCTAssertEqual(recorder.unregistered, 1, "so a server that did not hear still reaches nobody")
        XCTAssertFalse(push.delivers(to: "u1"))
        XCTAssertNil(push.device)

        await push.received(token: bytes)
        XCTAssertEqual(recorder.sent.count, 1, "a late token is nobody's")
    }

    func testADEV1745_signingOutDoesNotWaitForASilentServer() async {
        let push = registration(patience: 0.05)
        await push.signedIn(as: "u1")
        await push.received(token: bytes)
        recorder.forgetTakes = 30
        let start = Date()
        await push.signOut()
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testADEV1745_anAnswerThatArrivesAfterSigningOutIsDropped() async {
        let push = registration()
        await push.signedIn(as: "u1")
        recorder.whileSending = { await push.signOut() }
        await push.received(token: bytes)
        XCTAssertNil(push.device)
    }

    // MARK: - Answered elsewhere

    private let question: [AnyHashable: Any] = ["action": "waiting_on_you", "taskId": "a", "url": "/tasks/a"]
    private let mention: [AnyHashable: Any] = ["action": "chat_mention", "channelId": "c1", "messageId": "m1"]
    private let reminder: [AnyHashable: Any] = ["taskId": "a", "type": "task_reminder"]

    func testADEV1745_tappingThePushOpensTheTask() {
        XCTAssertEqual(NotificationTapRoute.route(userInfo: question), .open(.task("a")))
    }

    func testADEV1745_theSilentPushTakesDownWhatItNamesAndNeverAReminder() throws {
        func cleared(_ info: [String: Any]) throws -> NotificationsCleared {
            try XCTUnwrap(NotificationsCleared(userInfo: info.merging(["action": "notifications_cleared"]) { $1 }))
        }
        let task = try cleared(["all": false, "taskIds": ["a"], "channelIds": [String](), "unreadCount": 0])
        XCTAssertTrue(task.covers(userInfo: question))
        XCTAssertFalse(task.covers(userInfo: mention))
        XCTAssertFalse(task.covers(userInfo: reminder))
        XCTAssertFalse(try cleared(["taskIds": ["b"]]).covers(userInfo: question))
        XCTAssertTrue(try cleared(["channelIds": ["c1"]]).covers(userInfo: mention))

        let all = try cleared(["all": true])
        XCTAssertTrue(all.covers(userInfo: question))
        XCTAssertTrue(all.covers(userInfo: mention))
        XCTAssertFalse(all.covers(userInfo: reminder))
        XCTAssertNil(NotificationsCleared(userInfo: question), "a push to show is not one to clear")
    }

    // MARK: - The Info.plists

    func testADEV1745_theAppMayBeWokenByASilentPush() throws {
        for name in ["Info.plist", "Info-Debug.plist"] {
            let url = try RepositoryLocator.repositoryRoot().appendingPathComponent(name)
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            let modes = (plist as? [String: Any])?["UIBackgroundModes"] as? [String] ?? []
            XCTAssertTrue(modes.contains("remote-notification"), name)
        }
    }
}
