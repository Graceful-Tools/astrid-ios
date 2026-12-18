//  AnalyticsPlatformHeaderTests.swift
//  Regression for task 119cabc3 — "[mac] make sure that mac app is registered in Astrid Analytics."
//
//  The apps sent NOTHING that identified them: no `x-platform` header and no custom user agent,
//  on any of AstridAPIClient's three request builders. The server's `detectPlatform()` therefore
//  fell back to sniffing the user agent URLSession composes for us, which matches on `AstridApp/`
//  or `Astrid/` — and the bundle name produces `Astrid App/231 CFNetwork/…`, containing neither.
//
//  So this is not only "Mac is missing from the dashboard". Mac had no bucket to land in at all
//  (the server's platform list has no MAC_APP), and iOS was very likely being counted as UNKNOWN.
//
//  The fix is to STATE the platform rather than let it be inferred. These pin the value, because
//  it is a cross-repo contract: `lib/analytics-events.ts` matches `x-platform` exactly, so a typo
//  here is silently indistinguishable from sending nothing.

import XCTest
@testable import Astrid_App

final class AnalyticsPlatformHeaderTests: XCTestCase {

    /// The wire values the server matches. Changing either is a contract change with astrid-web.
    func testTheWireValuesMatchWhatTheServerLooksFor() {
        XCTAssertEqual(AnalyticsPlatformHeader.iOS, "ios-app")
        XCTAssertEqual(AnalyticsPlatformHeader.mac, "mac-app")
        XCTAssertEqual(AnalyticsPlatformHeader.headerName, "x-platform")
    }

    /// This build says exactly one thing about itself, and on iOS it is the iOS value.
    /// (The Mac target compiles the same file and gets `mac-app` from the same switch.)
    func testThisBuildIdentifiesItself() {
        #if os(macOS)
        XCTAssertEqual(AnalyticsPlatformHeader.current, AnalyticsPlatformHeader.mac)
        #else
        XCTAssertEqual(AnalyticsPlatformHeader.current, AnalyticsPlatformHeader.iOS)
        #endif
    }

    // MARK: - ADEV-937: the build on every request (`x-app-version`)

    /// The header name the server reads (astrid-web ADEV-936, `lib/analytics-events.ts`).
    func testTheAppVersionHeaderNameMatchesTheServer_ADEV937() {
        XCTAssertEqual(AnalyticsPlatformHeader.appVersionHeaderName, "x-app-version")
    }

    /// The value is the BUILD number (`CFBundleVersion`), not the marketing version: old builds
    /// report their build through the user-agent fallback, and the server groups by exact string.
    func testTheAppVersionIsTheBuildNumber_ADEV937() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        XCTAssertNotNil(build)
        XCTAssertEqual(AnalyticsPlatformHeader.appVersion, build)
    }

    /// `apply` stamps both headers, so every Astrid-bound call site that states its platform also
    /// states its build.
    func testApplyStampsTheBuildBesideThePlatform_ADEV937() {
        var request = URLRequest(url: URL(string: "https://www.astrid.cc/api/v1/tasks")!)
        AnalyticsPlatformHeader.apply(to: &request)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-app-version"), AnalyticsPlatformHeader.appVersion)
        XCTAssertNotNil(request.value(forHTTPHeaderField: "x-app-version"))
    }

    /// A blank or missing build is left out, never sent empty.
    func testABlankBuildIsLeftOut_ADEV937() {
        XCTAssertNil(AnalyticsPlatformHeader.appVersion(from: nil))
        XCTAssertNil(AnalyticsPlatformHeader.appVersion(from: ["CFBundleVersion": "  "]))
        XCTAssertEqual(AnalyticsPlatformHeader.appVersion(from: ["CFBundleVersion": "263"]), "263")
    }
}
