import Foundation

/// Which app this build is, stated on every request (task 119cabc3).
///
/// The apps used to send nothing that identified them, so astrid-web's `detectPlatform()` fell
/// back to sniffing the user agent URLSession composes for us. It matches `AstridApp/` or
/// `Astrid/`; the bundle name yields `Astrid App/231 CFNetwork/…`, which contains neither — a
/// space where the slash is expected. Two consequences, and the second was the reported one:
///
///   - iOS traffic very likely landed in UNKNOWN rather than the iOS bucket
///   - the Mac had no bucket at all, since the server's platform list has no Mac entry
///
/// Stating the platform outright removes the guessing. `detectPlatform` checks this header
/// FIRST, before any user-agent matching, so it wins regardless of what Apple puts in the agent
/// string this OS release.
///
/// **Cross-repo contract.** These strings are matched exactly in `astrid-web`'s
/// `lib/analytics-events.ts`. A typo here is indistinguishable from sending nothing — the
/// dashboard simply keeps under-counting — which is why the values are pinned by tests.
enum AnalyticsPlatformHeader {

    static let headerName = "x-platform"

    /// Matches `AnalyticsPlatform.IOS_APP` on the server.
    static let iOS = "ios-app"

    /// Matches `AnalyticsPlatform.MAC_APP` — which does not exist server-side yet. Until it
    /// does, this value is unrecognised and the Mac falls through to UNKNOWN, exactly where it
    /// already was, so sending it early costs nothing.
    static let mac = "mac-app"

    /// What this build claims to be. One switch, so the two targets cannot drift.
    static var current: String {
        #if os(macOS)
        return mac
        #else
        return iOS
        #endif
    }

    /// Stamp the platform on a request bound for the Astrid backend (AITD-301).
    ///
    /// Every call site goes through this rather than restating the header name and value: the two
    /// clients did state them correctly, but `APIEndpoint` hardcoded `"ios-app"` — in a file the
    /// Mac target compiles too — and the SSE stream, the passkey calls, attachments and the OAuth
    /// token identified nothing at all. Mac activity cannot be told apart from iOS, or from
    /// nothing, unless it is stated on the way out.
    ///
    /// `setValue` rather than `addValue`: the server matches the value by equality, so a
    /// duplicated header would read as an unrecognised platform and land in UNKNOWN.
    ///
    /// **Astrid-bound requests only.** Vercel Blob uploads and Google's token endpoint are third
    /// parties; our analytics header is not theirs to receive.
    static func apply(to request: inout URLRequest) {
        request.setValue(current, forHTTPHeaderField: headerName)
        // The build beside the platform (ADEV-937), or nothing — never an empty value.
        if let appVersion {
            request.setValue(appVersion, forHTTPHeaderField: appVersionHeaderName)
        }
    }

    // MARK: - The build (ADEV-937)

    /// Which build this is, read by astrid-web (ADEV-936) into each analytics event's `appVersion`
    /// for the dashboard's App Versions card — the upgrade rate.
    static let appVersionHeaderName = "x-app-version"

    /// The BUILD number (`CFBundleVersion`, e.g. `263`), not the marketing version. Builds that
    /// predate this header report their build through the user-agent fallback
    /// (`Astrid App/<build> CFNetwork/…`), and the server groups by exact string, so the two must
    /// be the same number. Also handed to the core (`CoreSession`'s `appVersion`), whose requests
    /// carry no URLSession agent at all.
    static let appVersion: String? = appVersion(from: Bundle.main.infoDictionary)

    /// The build in an Info.plist, or nil when it is missing or blank.
    static func appVersion(from info: [String: Any]?) -> String? {
        guard let build = (info?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty else { return nil }
        return build
    }
}
