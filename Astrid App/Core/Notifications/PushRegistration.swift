//  PushRegistration.swift
//  ADEV-1745: register this device for Apple's pushes, so a task that starts waiting on the
//  signed-in person reaches them while the app is closed.
//
//  Shared by iOS and Mac; each app delegate only forwards what the system tells it. The device
//  registers when somebody with an account is signed in and has already allowed notifications. It
//  never asks for permission itself: `NotificationPromptManager` (iOS) and the Mac's launch do.
//
//  One question, one alert: once the server says it delivers pushes to this device, they replace
//  the local "waiting on you" notification (`WaitingOnYouNotifier`). Until then the local one stays.

import Combine
import Foundation
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// `POST /api/v1/users/me/apns-tokens`.
nonisolated struct PushDeviceRequest: Codable, Equatable {
    let token: String
    let environment: String
    let platform: String
    let bundleId: String
    /// This build takes a notification down when the server says it was read elsewhere.
    var clearsNotifications = true
}

nonisolated struct PushDeviceResponse: Codable {
    /// Whether the server can send to Apple at all. Nil from a server that does not say.
    let delivers: Bool?
}

@MainActor
final class PushRegistration {
    static let shared = PushRegistration()

    nonisolated static let defaultsKey = "push.device"
    /// The server is asked again after this long, since it may have started delivering.
    nonisolated static let confirmEvery: TimeInterval = 3600
    /// Signing out waits this long for the server to forget the device, and no longer.
    nonisolated static let signOutPatience: TimeInterval = 3

    /// What the server last accepted: this device's token, for this person.
    nonisolated struct Device: Codable, Equatable {
        var userId: String
        var token: String
        var delivers: Bool
    }

    /// What this talks to. A test hands in its own.
    struct Actions {
        /// Ask the system for a token. It answers through the app delegate.
        var register: @MainActor () -> Void
        var unregister: @MainActor () -> Void
        var isAuthorized: @MainActor () async -> Bool
        var send: @MainActor (PushDeviceRequest) async throws -> PushDeviceResponse
        var forget: @MainActor (_ token: String) async throws -> Void

        static let live = Actions(
            register: { PlatformApplication.registerForPushes() },
            unregister: { PlatformApplication.unregisterForPushes() },
            isAuthorized: { await NotificationManager.shared.checkPermissionStatus() == .authorized },
            send: { try await RemoteResourceService.shared.registerPushDevice($0) },
            forget: { try await RemoteResourceService.shared.forgetPushDevice(token: $0) })
    }

    private let defaults: UserDefaults
    private let actions: Actions
    private let patience: TimeInterval
    private let now: () -> Date
    /// Who is signed in with an account on the server, or nil.
    private var userId: String?
    private var confirmedAt: Date?
    private var subscriptions: Set<AnyCancellable> = []

    init(defaults: UserDefaults = .standard, actions: Actions? = nil,
         patience: TimeInterval = PushRegistration.signOutPatience, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.actions = actions ?? .live
        self.patience = patience
        self.now = now
    }

    // MARK: - Registering

    /// Follow who is signed in, and look again whenever the app comes to the front: permission may
    /// have been given in Settings. The app delegates call this; a test run never does.
    func start() {
        guard subscriptions.isEmpty else { return }
        let auth = AuthManager.shared
        Publishers.CombineLatest(auth.$isAuthenticated, auth.$currentUser)
            .map { isAuthenticated, user in isAuthenticated ? user?.id : nil }
            .removeDuplicates()
            .sink { [weak self] userId in
                guard let self else { return }
                _Concurrency.Task { await self.signedIn(as: userId) }
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: PlatformApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                _Concurrency.Task { await self.refresh() }
            }
            .store(in: &subscriptions)
    }

    /// An account that lives only on this device has no server to be pushed from.
    func signedIn(as userId: String?) async {
        self.userId = userId.flatMap { $0.hasPrefix(AuthManager.localUserIdPrefix) ? nil : $0 }
        confirmedAt = nil
        await refresh()
    }

    /// Register if it is this person's turn: signed in, and notifications allowed.
    func refresh() async {
        guard userId != nil else { return }
        if let confirmedAt, now().timeIntervalSince(confirmedAt) < Self.confirmEvery { return }
        guard await actions.isAuthorized(), userId != nil else { return }
        actions.register()
    }

    /// The system's token for this device, which can change between launches.
    func received(token data: Data) async {
        guard let userId else { return }
        let token = data.map { String(format: "%02x", $0) }.joined()
        // A new token makes the old answer wrong: nothing is delivered to it until the server knows.
        if let device, device.token != token || device.userId != userId { self.device = nil }
        do {
            let response = try await actions.send(.init(token: token, environment: Self.environment,
                                                        platform: Self.platform,
                                                        bundleId: Bundle.main.bundleIdentifier ?? ""))
            // Somebody signed out, or someone else in, while this was on its way.
            guard self.userId == userId else { return }
            device = Device(userId: userId, token: token, delivers: response.delivers ?? false)
            confirmedAt = now()
        } catch {
            AppLog.debug("⚠️ [Push] The server did not take this device: \(error)")
        }
    }

    /// No push will arrive, so the local notification is the one that counts.
    func failed(_ error: Error) {
        AppLog.debug("⚠️ [Push] This device could not register: \(error)")
        device = nil
    }

    // MARK: - Signing out

    /// Before the session goes: the server forgets this device, and so does the system, which is
    /// what still stops the pushes when the server cannot be reached.
    func signOut() async {
        userId = nil
        confirmedAt = nil
        guard let token = device?.token else { return }
        device = nil
        actions.unregister()
        let forget = actions.forget
        let patience = patience
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await forget(token) }
            group.addTask { try? await _Concurrency.Task.sleep(for: .seconds(patience)) }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: - One alert per question

    /// Whether the server's push is the one that tells `viewerId`, so nothing is posted here.
    func delivers(to viewerId: String) -> Bool {
        device.map { $0.userId == viewerId && $0.delivers } ?? false
    }

    private(set) var device: Device? {
        get { defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode(Device.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.defaultsKey) }
    }

    /// A build run from Xcode gets Apple's sandbox tokens; TestFlight and the App Store, production.
    nonisolated static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    nonisolated static var platform: String {
        #if os(macOS)
        "macos"
        #else
        "ios"
        #endif
    }
}

/// The server's silent push: something was read or answered on another device, so its
/// notification comes down here.
nonisolated struct NotificationsCleared: Equatable {
    static let action = "notifications_cleared"

    var all = false
    var taskIds: Set<String> = []
    var channelIds: Set<String> = []

    init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["action"] as? String == Self.action else { return nil }
        all = userInfo["all"] as? Bool ?? false
        taskIds = Set(userInfo["taskIds"] as? [String] ?? [])
        channelIds = Set(userInfo["channelIds"] as? [String] ?? [])
    }

    /// Never a due reminder: that is this device's own, and nobody has answered it.
    func covers(userInfo: [AnyHashable: Any]) -> Bool {
        guard case .open(let subject) = NotificationTapRoute.route(userInfo: userInfo) else { return false }
        if all { return true }
        return switch subject {
        case .task(let id): taskIds.contains(id)
        case .chat(let channelId, _): channelIds.contains(channelId)
        }
    }

    /// True when the push was one of these.
    @MainActor @discardableResult
    static func handle(userInfo: [AnyHashable: Any]) async -> Bool {
        guard let cleared = NotificationsCleared(userInfo: userInfo) else { return false }
        await WaitingOnYouNotifier.takeDown { cleared.covers(userInfo: $0.request.content.userInfo) }
        return true
    }
}

extension PlatformApplication {
    @MainActor static func registerForPushes() {
        #if canImport(UIKit)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif canImport(AppKit)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    @MainActor static func unregisterForPushes() {
        #if canImport(UIKit)
        UIApplication.shared.unregisterForRemoteNotifications()
        #elseif canImport(AppKit)
        NSApplication.shared.unregisterForRemoteNotifications()
        #endif
    }
}
