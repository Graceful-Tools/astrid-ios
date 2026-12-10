import Foundation

/// What the connected deployment actually offers.
///
/// Task 97208a72. Capabilities belong to the SERVER, not to this build: one binary can
/// point at different deployments (the DEBUG server picker does exactly that), so the
/// app cannot know at compile time whether Google Tasks sync exists. It asks
/// `GET /api/v1/capabilities`.
///
/// This is presentation only. Every capability is enforced server-side on its own
/// routes, so a stale or missing response costs the user a 404, never access they
/// should not have had.
///
/// Every field decodes with `decodeIfPresent ?? default`, not the synthesized decoder:
/// Swift's synthesized `init(from:)` THROWS on a missing key even when the property has
/// a default value, so a server that omits a section — an older deployment, or a newer
/// one that has reorganised — would fail the whole decode and blank out every capability.
/// One estimator the deployment offers (`/api/v1/capabilities` → `goalSignals.estimators`).
nonisolated struct EstimatorChoice: Codable, Equatable, Hashable, Sendable, Identifiable {
    let key: String
    let name: String
    var id: String { key }
}

struct ServerCapabilities: Codable, Equatable {

    struct Auth: Codable, Equatable {
        var google = true
        var apple = true
        var passkey = true
        /// GitHub and SSO are the EXCEPTION to "missing means offered" (AITD-465, spec §6.2):
        /// they need credentials a deployment has to configure, so a server that does not
        /// mention them has not got them. Defaulting these on would give every older deployment
        /// buttons that fail on tap.
        var github = false
        var sso = false
        /// The configured providers in button order, or nil from a server older than the list.
        /// Ids this build does not know are dropped, so a newer provider never draws a button
        /// that cannot sign in.
        var providers: [SignInProvider]?

        init() {}

        private struct ProviderEntry: Decodable {
            let id: String?
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            google = try c.decodeIfPresent(Bool.self, forKey: .google) ?? true
            apple = try c.decodeIfPresent(Bool.self, forKey: .apple) ?? true
            passkey = try c.decodeIfPresent(Bool.self, forKey: .passkey) ?? true
            github = try c.decodeIfPresent(Bool.self, forKey: .github) ?? false
            sso = try c.decodeIfPresent(Bool.self, forKey: .sso) ?? false
            // `try?`: a malformed list must not blank out the booleans above, which still work.
            if let entries = try? c.decodeIfPresent([ProviderEntry].self, forKey: .providers) {
                var seen: [SignInProvider] = []
                for case let provider? in entries.map({ $0.id.flatMap(SignInProvider.init(rawValue:)) })
                where !seen.contains(provider) {
                    seen.append(provider)
                }
                providers = seen
            }
        }

        private enum CodingKeys: String, CodingKey {
            case google, apple, passkey, github, sso, providers
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(google, forKey: .google)
            try c.encode(apple, forKey: .apple)
            try c.encode(passkey, forKey: .passkey)
            try c.encode(github, forKey: .github)
            try c.encode(sso, forKey: .sso)
            try c.encodeIfPresent(providers?.map { ["id": $0.rawValue] }, forKey: .providers)
        }
    }

    struct Sync: Codable, Equatable {
        var googleTasks = true
        var githubIssues = true

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            googleTasks = try c.decodeIfPresent(Bool.self, forKey: .googleTasks) ?? true
            githubIssues = try c.decodeIfPresent(Bool.self, forKey: .githubIssues) ?? true
        }
    }

    struct Integrations: Codable, Equatable {
        var mcp = true
        /// Custom Agents (OAuth + REST + SSE). `openclaw` is the legacy name of the same surface.
        var customAgents = true
        var openclaw = true
        var chatgptActions = true

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mcp = try c.decodeIfPresent(Bool.self, forKey: .mcp) ?? true
            customAgents = try c.decodeIfPresent(Bool.self, forKey: .customAgents) ?? true
            openclaw = try c.decodeIfPresent(Bool.self, forKey: .openclaw) ?? true
            chatgptActions = try c.decodeIfPresent(Bool.self, forKey: .chatgptActions) ?? true
        }
    }

    struct Services: Codable, Equatable {
        var emailToTask = true
        var calendarFeed = true

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            emailToTask = try c.decodeIfPresent(Bool.self, forKey: .emailToTask) ?? true
            calendarFeed = try c.decodeIfPresent(Bool.self, forKey: .calendarFeed) ?? true
        }
    }

    /// Product surfaces this deployment ships at all.
    ///
    /// Distinct from the per-user grant in FeatureFlagService: this says the
    /// feature EXISTS on this server, the flag says whether THIS USER has it.
    /// A client needs both — capability false hides the surface entirely,
    /// capability true with the flag false shows request-access.
    ///
    /// Defaults to true so a deployment older than the field is treated as
    /// shipping it, matching how every other capability here degrades.
    struct Product: Codable, Equatable {
        var projectMode = true

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            projectMode = try c.decodeIfPresent(Bool.self, forKey: .projectMode) ?? true
        }
    }

    /// The brand the connected deployment presents itself as.
    ///
    /// One binary can point at several deployments, so the brand cannot be purely a
    /// build-time value any more than the capability set could be. The build's own
    /// `Brand` supplies the defaults — what the app shows before the first fetch, and
    /// what it falls back to for anything the server does not send.
    ///
    /// TEXT ONLY, and every field is validated. Since ADEV-118 a person can point a
    /// release build at any https server from the sign-in screen, so this IS input the
    /// person (or whoever talked them into typing an address) chose, rendered directly
    /// into the app's chrome. Blank, overlong, control and bidi-override values fall back
    /// rather than render.
    ///
    /// Deliberately NOT here:
    ///   host / agentEmailDomain — trust boundaries. A server claiming a different brand
    ///     domain would be telling the client which cookies to clear and which Universal
    ///     Links belong to it.
    ///   accentColor — Theme resolves colours once at launch (`static let`) so no render
    ///     ever parses a hex string. Server-driven colour would mean an observable theme
    ///     and a cost on every colour read. Text is free to swap; colour is not.
    struct BrandInfo: Codable, Equatable {
        /// Longest value accepted. A name beyond this breaks the sign-in lockup, and an
        /// unbounded one is a cheap way to make the app unusable.
        static let maxValueLength = 64

        var appName: String?
        var wordmark: String?
        var slogan: String?
        var agentName: String?
        /// The public list Report an Issue opens, or nil when this deployment names none —
        /// then the app opens the deployment's web instead (AITD-571). A list id is a row in
        /// the deployment's own database, so only the server can name it: the compiled-in
        /// constant it replaces sent white-label users to Astrid's own feedback board.
        var feedbackListId: String?

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            appName = Self.sanitize(try c.decodeIfPresent(String.self, forKey: .appName))
            wordmark = Self.sanitize(try c.decodeIfPresent(String.self, forKey: .wordmark))
            slogan = Self.sanitize(try c.decodeIfPresent(String.self, forKey: .slogan))
            agentName = Self.sanitize(try c.decodeIfPresent(String.self, forKey: .agentName))
            feedbackListId = Self.sanitizeListId(try c.decodeIfPresent(String.self, forKey: .feedbackListId))
        }

        /// Blank is how a brand profile turns the feature off, not an id. The id is put into
        /// a URL path, so only id characters pass — the same alphabet as uuids and cuids.
        static func sanitizeListId(_ raw: String?) -> String? {
            guard let trimmed = sanitize(raw) else { return nil }
            let allowed = CharacterSet(charactersIn:
                "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
            guard trimmed.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
            return trimmed
        }

        /// Trim, then reject anything that cannot be a brand value.
        static func sanitize(_ raw: String?) -> String? {
            guard let raw else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= maxValueLength else { return nil }
            // `.controlCharacters` is doing MORE work than its name suggests, and the
            // extra work is load-bearing: Foundation defines it as Unicode categories Cc
            // AND Cf, so it also rejects bidirectional overrides (U+202E and friends) and
            // zero-width characters. U+202E reverses rendering — the classic way to make
            // a string display as something other than what it says, which on a sign-in
            // lockup is a spoofing primitive.
            //
            // Narrowing this to "reject newlines" would look equivalent and silently
            // reopen that hole. ServerBrandTests pins both behaviours, and the narrowing
            // has been mutation-tested to fail them.
            guard trimmed.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return trimmed
        }

        // The build's value is the fallback for every field.

        var resolvedAppName: String { appName ?? Brand.appName }

        /// Falls back to the lowercased SERVER name, not to the build's wordmark — a
        /// deployment that sent "Acme" and no wordmark means Acme, not astrid.
        var resolvedWordmark: String {
            wordmark ?? appName?.lowercased() ?? Brand.wordmark
        }

        var resolvedSlogan: String { slogan ?? Brand.slogan }

        var resolvedAgentName: String {
            agentName ?? appName ?? Brand.agentName
        }
    }

    /// The brand's VOICE — reminder nags, and captions for the default lists.
    ///
    /// Not identity but personality: Astrid's "I die a little every time you ignore me"
    /// is the kind of line a partner replaces wholesale rather than translates. Native
    /// clients each shipped their own copy of the set, so a partner had to replace it
    /// once per platform with nothing keeping them in step.
    ///
    /// Absent for any deployment that overrides nothing, which is the common case — the
    /// endpoint carries what DIFFERS, so Astrid pays no bytes for this.
    struct BrandCopy: Codable, Equatable {
        struct Reminders: Codable, Equatable {
            var general: [String]?
            var due: [String]?
            var responses: [String]?

            init() {}

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                general = try c.decodeIfPresent([String].self, forKey: .general)
                due = try c.decodeIfPresent([String].self, forKey: .due)
                responses = try c.decodeIfPresent([String].self, forKey: .responses)
            }
        }

        var reminders: Reminders?

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            reminders = try c.decodeIfPresent(Reminders.self, forKey: .reminders)
        }
    }

    var auth = Auth()
    var sync = Sync()
    var integrations = Integrations()
    var services = Services()
    var product = Product()
    var brand = BrandInfo()
    var copy: BrandCopy?
    var meta = Meta()
    var goalSignals = GoalSignalsOffering()

    /// What goal signals offers on this deployment (ADEV-329; web `goalSignalsOffering`). Empty
    /// and absent both mean "offer nothing" — the opposite of the groups above, because every
    /// entry here names a service that has to be configured, and a button for one that is not
    /// would only fail.
    struct GoalSignalsOffering: Codable, Equatable {
        var estimators: [EstimatorChoice] = []
        /// The services a goal may read a metric from, an experiment may wait on, and whether a
        /// custom endpoint may be typed (ADEV-542). Passed unchanged to core's
        /// `projectSourceOffering`, which decides what to offer.
        var metricSources: [EstimatorChoice] = []
        var experimentSources: [EstimatorChoice] = []
        var customEndpoints = false

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            estimators = (try? c.decodeIfPresent([EstimatorChoice].self, forKey: .estimators)) ?? []
            metricSources = (try? c.decodeIfPresent([EstimatorChoice].self, forKey: .metricSources)) ?? []
            experimentSources = (try? c.decodeIfPresent([EstimatorChoice].self, forKey: .experimentSources)) ?? []
            customEndpoints = (try? c.decodeIfPresent(Bool.self, forKey: .customEndpoints)) ?? false
        }
    }

    var speech = SpeechOffering()

    /// Where the on-device speech model for voice add-task comes from (ADEV-745; web ADEV-768,
    /// `lib/speech-model.ts`). Absent means voice add is not offered — like goal signals and
    /// unlike the groups above, because the model is a third-party download that a partner has to
    /// choose, so failing open would send their users somewhere they never agreed to.
    ///
    /// The address is the server's to give (`docs/NETWORK_POLICY.md`, "Addresses your server
    /// returns"), and every field is validated, since it becomes a download URL.
    struct SpeechOffering: Codable, Equatable {
        struct Model: Codable, Equatable {
            let endpoint: URL
            let repo: String
            let variant: String
            let sizeBytes: Int64

            init?(endpoint: URL, repo: String, variant: String, sizeBytes: Int64) {
                guard endpoint.scheme?.lowercased() == "https", endpoint.host?.isEmpty == false,
                      endpoint.user == nil, endpoint.password == nil,
                      Self.isSafeRepo(repo), Self.isSafeName(variant), sizeBytes > 0 else { return nil }
                self.endpoint = endpoint
                self.repo = repo
                self.variant = variant
                self.sizeBytes = sizeBytes
            }

            private struct Wire: Decodable {
                let endpoint: String
                let repo: String
                let variant: String
                let sizeBytes: Int64
            }

            init(from decoder: Decoder) throws {
                let wire = try Wire(from: decoder)
                guard let url = URL(string: wire.endpoint),
                      let model = Model(endpoint: url, repo: wire.repo, variant: wire.variant, sizeBytes: wire.sizeBytes)
                else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                               debugDescription: "unsafe speech model")) }
                self = model
            }

            /// `owner/name`, each segment a safe path name.
            static func isSafeRepo(_ repo: String) -> Bool {
                let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
                return parts.count == 2 && parts.allSatisfy { isSafeName(String($0)) }
            }

            /// One path segment: letters, digits, `.`, `_`, `-`, and never only dots.
            static func isSafeName(_ name: String) -> Bool {
                let allowed = CharacterSet(charactersIn:
                    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
                return !name.isEmpty && name.count <= 128
                    && name.unicodeScalars.allSatisfy(allowed.contains)
                    && !name.allSatisfy { $0 == "." }
            }
        }

        var model: Model?

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = try? c.decodeIfPresent(Model.self, forKey: .model)
        }
    }

    /// Which API this server speaks (ADEV-121). `apiLevel` rises by one whenever the server
    /// gains behaviour a client may depend on (astrid-web `lib/api-level.ts`); a server older
    /// than the field sends none, read as level 0.
    struct Meta: Codable, Equatable {
        var apiVersion: String?
        var apiLevel: Int?

        init() {}

        var level: Int { apiLevel ?? 0 }
    }

    /// Assume everything is available.
    ///
    /// Used before the first fetch and when the request fails — including against an
    /// older server that has no such endpoint. Failing OPEN is deliberate: hiding a
    /// feature the server does support is a worse outcome than showing an entry point
    /// that answers 404, and the server is the real boundary either way.
    static let permissive = ServerCapabilities()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        auth = try c.decodeIfPresent(Auth.self, forKey: .auth) ?? Auth()
        sync = try c.decodeIfPresent(Sync.self, forKey: .sync) ?? Sync()
        integrations = try c.decodeIfPresent(Integrations.self, forKey: .integrations) ?? Integrations()
        services = try c.decodeIfPresent(Services.self, forKey: .services) ?? Services()
        product = try c.decodeIfPresent(Product.self, forKey: .product) ?? Product()
        brand = try c.decodeIfPresent(BrandInfo.self, forKey: .brand) ?? BrandInfo()
        copy = try c.decodeIfPresent(BrandCopy.self, forKey: .copy)
        meta = (try? c.decodeIfPresent(Meta.self, forKey: .meta)) ?? Meta()
        goalSignals = (try? c.decodeIfPresent(GoalSignalsOffering.self, forKey: .goalSignals)) ?? GoalSignalsOffering()
        speech = (try? c.decodeIfPresent(SpeechOffering.self, forKey: .speech)) ?? SpeechOffering()
    }
}

/// Whether voice add-task is offered, and what the mic does when tapped (ADEV-745).
///
/// The model is never part of the app: the person opts in to a one-time download on the first
/// tap, may hold it to Wi-Fi, and can turn voice add off in Settings.
enum VoiceAdd {
    enum State: Equatable {
        /// No mic: the server offers no model, or the person turned voice add off.
        case hidden
        /// The mic shows; tapping it asks before downloading this many bytes.
        case needsDownload(bytes: Int64)
        /// The model is on the device; tapping the mic listens.
        case ready
    }

    static func state(model: ServerCapabilities.SpeechOffering.Model?, enabled: Bool, modelInstalled: Bool) -> State {
        guard let model, enabled else { return .hidden }
        return modelInstalled ? .ready : .needsDownload(bytes: model.sizeBytes)
    }

    /// A Wi-Fi-only download waits while the network is expensive (cellular or a hotspot).
    static func mayDownload(wifiOnly: Bool, onExpensiveNetwork: Bool) -> Bool {
        !(wifiOnly && onExpensiveNetwork)
    }
}
