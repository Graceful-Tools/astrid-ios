import AstridCore
import Combine
import Foundation

enum AstridFeature: String, Codable, CaseIterable {
    case googleTasks = "google_tasks"
    /// Projects and status boards. Granted per user by an admin, so the phone
    /// must ask the server rather than assume (AWTD-566). Pairs with
    /// ServerCapabilities.product.projectMode, which says whether the
    /// deployment ships it at all.
    case projectMode = "project_mode"
    /// Public lists for every user (web ADEV-884). Off hides both public sidebar sections and the
    /// public browser (ADEV-890). The server reads a missing row as on, and so does the app.
    case publicLists = "public_lists"
    /// The people in a project on each of its lists' Membership tab, and adding somebody to the
    /// whole project (ADEV-1583, web ADEV-1580).
    case projectMembers = "project_members"
}

struct FeatureFlagSnapshot: Codable, Equatable {
    var version: Int
    var features: [String: Bool]
    var updatedAt: Date

    static func defaultValue(for feature: AstridFeature) -> Bool {
        switch feature {
        case .googleTasks: false
        // Off until the server says otherwise. Project Mode is granted per
        // user by an admin, so defaulting to true would show Projects to
        // someone who has not been granted them and then 403 on every write.
        case .projectMode: false
        // On unless the server says off: a missing key is on there too (ADEV-884), so an older
        // server or a pre-flag cache never takes public lists away.
        case .publicLists: true
        // The server refuses every change to a project's people while it is off.
        case .projectMembers: false
        }
    }

    func isEnabled(_ feature: AstridFeature) -> Bool {
        features[feature.rawValue] ?? Self.defaultValue(for: feature)
    }
}

/// The core's `featureFlags` answer: every flag the server sends, rollouts included, and the
/// version a `featureFlagsUpdated` frame is compared against. An older server sends no version,
/// which the core passes on as null; that reads as 0.
nonisolated struct EffectiveFeaturesResponse: Codable, Sendable {
    let version: Int
    let features: [String: Bool]

    init(version: Int, features: [String: Bool]) {
        self.version = version
        self.features = features
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
        features = try container.decodeIfPresent([String: Bool].self, forKey: .features) ?? [:]
    }
}

/// The astrid-core command behind the flag map (AITD-620). The route, the conditional request
/// and the 304 are the core's (`services/account.rs`); offline it fails rather than answering an
/// old copy, so the service below stays on its own cache.
enum FeatureFlagCommands {
    static func flags() -> CoreCommand {
        CoreCommand(kind: "featureFlags")
    }
}

struct FeatureFlagLaunchDecision: Equatable {
    let shouldRefresh: Bool
    let nextLaunchCount: Int
}

enum FeatureFlagLaunchPolicy {
    nonisolated static let defaultTTL: TimeInterval = 15 * 60

    nonisolated static func decision(
        previousLaunchCount: Int,
        cacheUpdatedAt: Date?,
        now: Date,
        ttl: TimeInterval = defaultTTL
    ) -> FeatureFlagLaunchDecision {
        let next = previousLaunchCount + 1
        guard previousLaunchCount > 0 else {
            return FeatureFlagLaunchDecision(shouldRefresh: false, nextLaunchCount: next)
        }
        let stale = cacheUpdatedAt.map { now.timeIntervalSince($0) >= ttl } ?? true
        return FeatureFlagLaunchDecision(shouldRefresh: stale, nextLaunchCount: next)
    }
}

enum FeatureFlagRefreshPolicy {
    nonisolated static func shouldRefresh(refreshEligibleThisLaunch: Bool, force: Bool) -> Bool {
        force || refreshEligibleThisLaunch
    }
}

/// Cached, user-scoped remote feature entitlements. Initialization performs
/// local reads only; networking is scheduled after the first frame and never
/// occurs on the first-ever app launch.
@MainActor
final class FeatureFlagService: ObservableObject {
    static let shared = FeatureFlagService()
    private static let launchCountKey = "featureFlags.launchCount"
    private static let refreshEligibleKey = "featureFlags.refreshEligibleThisLaunch"

    @Published private(set) var snapshot = FeatureFlagSnapshot(version: 0, features: [:], updatedAt: .distantPast)
    private var isRefreshing = false
    private var observers: [NSObjectProtocol] = []

    static func recordAppLaunch(defaults: UserDefaults = .standard) {
        let previous = defaults.integer(forKey: launchCountKey)
        defaults.set(previous + 1, forKey: launchCountKey)
        defaults.set(previous > 0, forKey: refreshEligibleKey)
    }

    private init() {
        if let userId = UserDefaults.standard.string(forKey: Constants.UserDefaults.userId) {
            loadCachedSnapshot(userId: userId)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .featureFlagsUpdated, object: nil, queue: .main) { [weak self] note in
            let version = note.userInfo?["version"] as? Int ?? 0
            _Concurrency.Task { @MainActor [weak self] in
                guard let self, version > self.snapshot.version else { return }
                await self.refreshIfStale(force: true)
            }
        })
        observers.append(center.addObserver(forName: PlatformApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            _Concurrency.Task { @MainActor [weak self] in await self?.refreshIfStale() }
        })
    }

    func isEnabled(_ feature: AstridFeature) -> Bool {
        snapshot.isEnabled(feature)
    }

    func refreshIfStale(userId explicitUserId: String? = nil, force: Bool = false) async {
        guard FeatureFlagRefreshPolicy.shouldRefresh(
            refreshEligibleThisLaunch: UserDefaults.standard.bool(forKey: Self.refreshEligibleKey),
            force: force
        ) else { return }
        let userId = explicitUserId
            ?? AuthManager.shared.currentUser?.id
            ?? UserDefaults.standard.string(forKey: Constants.UserDefaults.userId)
        guard let userId, !isRefreshing else { return }
        loadCachedSnapshot(userId: userId)
        if !force, Date().timeIntervalSince(snapshot.updatedAt) < FeatureFlagLaunchPolicy.defaultTTL { return }

        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let response = try await AppCore.shared.session.run(FeatureFlagCommands.flags(),
                                                                as: EffectiveFeaturesResponse.self)
            let next = FeatureFlagSnapshot(version: response.version, features: response.features, updatedAt: Date())
            snapshot = next
            if let data = try? JSONEncoder().encode(next) {
                UserDefaults.standard.set(data, forKey: cacheKey(userId: userId))
            }
            NotificationCenter.default.post(name: .featureFlagsDidChange, object: nil)
        } catch {
            // Cached/default flags remain authoritative while offline.
        }
    }

    func clearCache(userId: String?) {
        if let userId { UserDefaults.standard.removeObject(forKey: cacheKey(userId: userId)) }
        snapshot = FeatureFlagSnapshot(version: 0, features: [:], updatedAt: .distantPast)
    }

    private func loadCachedSnapshot(userId: String) {
        guard let data = UserDefaults.standard.data(forKey: cacheKey(userId: userId)),
              let cached = try? JSONDecoder().decode(FeatureFlagSnapshot.self, from: data) else { return }
        if cached != snapshot { snapshot = cached }
    }

    private func cacheKey(userId: String) -> String { "featureFlags.snapshot.\(userId)" }
}

extension Notification.Name {
    static let featureFlagsUpdated = Notification.Name("featureFlagsUpdated")
    static let featureFlagsDidChange = Notification.Name("featureFlagsDidChange")
}
