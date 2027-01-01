import Foundation

/// What a UI-test run is, and what credential it may use (tasks 44a9cea5, b7fd8f70).
///
/// **Why this type exists at all.** Six places re-derived
/// `ProcessInfo.processInfo.arguments.contains("-uiTesting")` — the Core Data store, the
/// keychain, cookie isolation, the outbox, connection-mode persistence — while every UI test
/// launched the app with `--uitesting`. One dash and a lowercase T apart, so **none of those
/// guards ever engaged**. The comment on the keychain guard describes what they exist to
/// prevent, in the past tense: a UI test once created lists in the real account. One
/// definition, in one place, is the fix.
///
/// **Why it also owns the credential.** Fixing the spelling alone would have made the second
/// problem permanent. A blanked keychain means the app can never be signed in under test,
/// and the suite skipped every signed-in test for exactly that reason — ten minutes per
/// device to assert eight things about the sign-in screen.
///
/// So the isolation distinguishes two things that used to be one:
///
///   - **the user's real credential**, which stays unreachable under test, and
///   - **a credential this run was explicitly handed**, which is the dedicated
///     `uitest@astrid.cc` account (`astrid-web/scripts/uitest-account.ts`).
///
/// The asymmetry is deliberate. Nothing is inherited; a test is signed in only when someone
/// passed it a session, and only for as long as that session lasts.
enum UITestSession {

    /// Accepted spellings of the flag.
    ///
    /// `--uitesting` is here on purpose. It is what the suite has actually been passing, and
    /// rejecting it would mean the guards keep not engaging until every test file is updated
    /// — which is the status quo, and the status quo is a suite running against a real
    /// account. Accepting both makes the protection work now; the tests pass `-uiTesting`
    /// from this change on.
    nonisolated static let flags: Set<String> = ["-uiTesting", "--uitesting", "--uiTesting"]

    /// Launch argument carrying the session cookie.
    static let cookieArgument = "-uiTestSessionCookie"

    /// Environment variable carrying the session cookie. Preferred in CI: an argument list is
    /// visible in `ps`, an environment variable is not.
    static let cookieEnvironmentKey = "ASTRID_UITEST_COOKIE"

    nonisolated static func isUITesting(arguments: [String]) -> Bool {
        arguments.contains { flags.contains($0) }
    }

    /// Whether this run must not open interrupting prompts — the push-notification ask, the
    /// review ask, anything modal that arrives on a timer rather than on a tap.
    ///
    /// **This is what made the UI suite look broken** (task b86c97c5). `AstridApp` fires the
    /// push prompt one second after `isAuthenticated` turns true, and the whole point of the
    /// suite's injected session is to turn it true — so every run was interrupted by
    /// construction. A modal alert makes every element beneath it report `isHittable == false`
    /// and swallows every tap, so a row tap never reached the row and "Task Details" never
    /// appeared. Three investigations blamed the query, the sidebar, and finally XCUITest
    /// itself, because the alert is off to the side of the thing you are looking at.
    ///
    /// Derived from the flag rather than spelled again: six places once re-derived
    /// `-uiTesting` and all six were wrong together, which is why this type exists.
    static func suppressesInterruptingPrompts(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments)
    }

    /// The live answer for this process.
    static var suppressesInterruptingPrompts: Bool { isUITesting }

    /// The live answer for this process.
    nonisolated static let isUITesting = isUITesting(arguments: ProcessInfo.processInfo.arguments)

    /// The session cookie this test run was handed, or nil.
    ///
    /// **Only under the flag.** A stray `ASTRID_UITEST_COOKIE` in someone's shell must not
    /// quietly point the real app at the test account — that is the same class of accident
    /// as the one this file exists to prevent, pointed the other way.
    static func injectedCookie(arguments: [String], environment: [String: String]) -> String? {
        guard isUITesting(arguments: arguments) else { return nil }

        if let index = arguments.firstIndex(of: cookieArgument),
           // A trailing flag with no value must not read past the end.
           index + 1 < arguments.count {
            if let value = nonEmpty(arguments[index + 1]) { return value }
        }
        return nonEmpty(environment[cookieEnvironmentKey])
    }

    /// The live answer for this process.
    static var injectedCookie: String? {
        injectedCookie(arguments: ProcessInfo.processInfo.arguments,
                       environment: ProcessInfo.processInfo.environment)
    }

    /// Which server a run talks to.
    ///
    /// **Why this lives here.** The injected credential is a session for `uitest@astrid.cc` on
    /// PRODUCTION. A Debug build defaults to `http://localhost:3000`, so the app was sending a
    /// production cookie to a dev server that was not running — the request failed, auth fell
    /// through to "not signed in", and every test that needed an account skipped itself. The
    /// account was real, the cookie arrived, and the app still showed the welcome screen; it
    /// took a simulator console log to see that the host was wrong (task 44a9cea5).
    ///
    /// A credential and a host are one decision, not two. Under the flag, the run goes to
    /// production regardless of the Debug default.
    ///
    /// **The debug preference is ignored too, deliberately.** UI tests share the shipping bundle
    /// id, so `debug_server_url` is the DEVELOPER'S setting sitting in the same container. A run
    /// that inherited it would point at whatever host they last used and fail somewhere else
    /// entirely — the same class of leak the keychain guard exists to prevent.
    ///
    /// **`uiTestBaseURL` is the one exception, and it is explicit** (AITD-527): a run handed
    /// `-uiTestBaseURL <url>` goes there instead of production, so a staging deploy can be
    /// tested before it ships. Unlike the debug preference, nobody inherits it — the test
    /// runner passes it per launch — and outside a test run it is ignored.
    static func resolvedBaseURL(isUITesting: Bool,
                                isOffline: Bool = false,
                                uiTestBaseURL: String? = nil,
                                debugPreference: String?,
                                defaultURL: String,
                                productionURL: String) -> String {
        if isUITesting && isOffline { return unreachableBaseURL }
        if isUITesting { return nonEmpty(uiTestBaseURL) ?? productionURL }
        if let preference = nonEmpty(debugPreference) { return preference }
        return defaultURL
    }

    /// An unset shell variable expands to the empty string, and a blank credential produces a
    /// puzzling 401 rather than an obviously signed-out app.
    /// The launch argument that points a UI-test run at another server (AITD-527).
    static let baseURLArgument = "-uiTestBaseURL"

    /// The server this run was told to use, or nil for production.
    ///
    /// Only under the UI-test flag, and only an http(s) URL with a host: a malformed value
    /// would point the run at nothing, which fails exactly like being signed out. A trailing
    /// slash is dropped, since every path the app builds starts with one.
    static func baseURLOverride(arguments: [String]) -> String? {
        guard isUITesting(arguments: arguments),
              let index = arguments.firstIndex(of: baseURLArgument),
              index + 1 < arguments.count,
              var value = nonEmpty(arguments[index + 1]),
              let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty
        else { return nil }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    static var baseURLOverride: String? {
        baseURLOverride(arguments: ProcessInfo.processInfo.arguments)
    }

    /// The launch argument that cuts a UI-test run off from every server (AITD-528).
    ///
    /// The Outbox journey quick-adds with no network and relaunches online to see the write
    /// arrive. The simulator cannot be taken offline from a test, so the app is pointed at an
    /// address nothing listens on: every request — the core's, `AstridAPIClient`'s, `AstridHTTP`'s,
    /// all of which build on `Constants.API.baseURL` — fails at once, the way a dead network does.
    static let offlineArgument = "-uiTestOffline"

    /// Loopback's discard port: refused immediately, never reaches anyone.
    static let unreachableBaseURL = "http://127.0.0.1:9"

    /// Only under the UI-test flag, so a stray argument can never take the real app offline.
    nonisolated static func isOffline(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments) && arguments.contains(offlineArgument)
    }

    static var isOffline: Bool { isOffline(arguments: ProcessInfo.processInfo.arguments) }

    /// The launch argument naming the run's scratch cache, so a relaunch reopens it (AITD-528).
    ///
    /// Each UI-test process otherwise gets a fresh one (`AppCore.uiTestCacheURL`), which is the
    /// right default and the wrong thing for a write queued offline: the relaunch that should
    /// deliver it would open an empty journal.
    static let cacheNameArgument = "-uiTestCacheName"

    /// The name, if it is one: letters, digits and dashes only, since it becomes a directory.
    nonisolated static func cacheName(arguments: [String]) -> String? {
        guard isUITesting(arguments: arguments),
              let index = arguments.firstIndex(of: cacheNameArgument),
              index + 1 < arguments.count
        else { return nil }
        let value = arguments[index + 1]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        guard !value.isEmpty, value.count <= 64,
              value.unicodeScalars.allSatisfy({ allowed.contains($0) && $0.isASCII })
        else { return nil }
        return value
    }

    /// The launch argument that opens the app on a project's board (ADEV-1145). A board cannot be
    /// reached without an account: the server makes the project. This opens the project view on an
    /// empty stand-in project, so a gesture test drives the real shell and the real `PagedBoard`,
    /// drawn with the core's own columns.
    static let projectBoardArgument = "-uiTestProjectBoard"

    /// The stand-in project's id.
    nonisolated static let projectBoardId = "ui-test-board"

    /// Only under the UI-test flag.
    nonisolated static func opensProjectBoard(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments) && arguments.contains(projectBoardArgument)
    }

    static var opensProjectBoard: Bool { opensProjectBoard(arguments: ProcessInfo.processInfo.arguments) }

    #if DEBUG
    /// The launch argument that fills the sidebar with stand-in lists, more than fit on a phone, so
    /// it scrolls as a real account's does (ADEV-1161). Offline there are none to show. Debug only:
    /// a shipped app has no stand-in lists to show.
    static let longSidebarArgument = "-uiTestLongSidebar"

    /// Only under the UI-test flag.
    nonisolated static func fillsSidebar(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments) && arguments.contains(longSidebarArgument)
    }

    /// The launch argument that shows where the finger is, for a filmed run to be timed from
    /// (ADEV-1219, `UITestFingerMarker`).
    static let fingerMarkerArgument = "-uiTestFingerMarker"

    /// Only under the UI-test flag.
    nonisolated static func marksFinger(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments) && arguments.contains(fingerMarkerArgument)
    }

    /// The launch argument that draws the voice mics on a simulator, which has no on-device speech
    /// and so never shows them (ADEV-1351). It draws them; dictation still cannot start there.
    static let micArgument = "-uiTestMic"

    /// Only under the UI-test flag.
    nonisolated static func showsMic(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments) && arguments.contains(micArgument)
    }

    /// The launch argument that fills the bell's list, followed by the id of the task its rows open
    /// (ADEV-1407): a fresh test account has been told about nothing.
    static let notificationsArgument = "-uiTestNotifications"

    /// The task id, only under the UI-test flag.
    nonisolated static func notificationsTaskId(arguments: [String]) -> String? {
        value(of: notificationsArgument, in: arguments)
    }

    /// With it, a mention in this list's messages comes first (ADEV-1704).
    static let notificationsChatArgument = "-uiTestNotificationsChat"

    nonisolated static func notificationsChatListId(arguments: [String]) -> String? {
        value(of: notificationsChatArgument, in: arguments)
    }

    nonisolated private static func value(of argument: String, in arguments: [String]) -> String? {
        guard isUITesting(arguments: arguments),
              let index = arguments.firstIndex(of: argument),
              index + 1 < arguments.count, !arguments[index + 1].isEmpty
        else { return nil }
        return arguments[index + 1]
    }

    /// The stand-in lists, empty in every other run.
    static let standInSidebarLists: [TaskList] = fillsSidebar(arguments: ProcessInfo.processInfo.arguments)
        ? (1...40).map { TaskList(id: "ui-test-list-\($0)", name: "List \($0)") } : []

    /// The launch argument that puts a stand-in project in the sidebar, holding one list
    /// (ADEV-1267): offline there is none to show or hide the lists of.
    static let sidebarProjectArgument = "-uiTestSidebarProject"

    /// Only under the UI-test flag.
    nonisolated static func showsSidebarProject(arguments: [String]) -> Bool {
        isUITesting(arguments: arguments) && arguments.contains(sidebarProjectArgument)
    }

    /// The stand-in project's sidebar section, nil in every other run.
    static let standInSidebarProject: SidebarProjectEntry? = {
        guard showsSidebarProject(arguments: ProcessInfo.processInfo.arguments) else { return nil }
        let project = Project(id: projectBoardId, name: "Project")
        return SidebarProjectEntry(project: project, name: project.name,
                                   lists: [TaskList(id: "ui-test-project-list", name: "Project list")])
    }()
    #endif

    /// The launch argument that stands in for the Share Extension (AITD-542). A test cannot drive
    /// the system share sheet, so the app queues a share titled with this value in the App Group
    /// at launch — exactly what the extension writes — and the ordinary drain makes it a task.
    static let sharePayloadArgument = "-uiTestSharePayload"

    /// The same, queued when the app goes to the background: a share from Safari while Astrid is
    /// suspended (ADEV-1656).
    static let backgroundSharePayloadArgument = "-uiTestShareInBackground"

    /// The title to queue, only under the UI-test flag.
    nonisolated static func sharePayload(arguments: [String], named argument: String = sharePayloadArgument) -> String? {
        guard isUITesting(arguments: arguments),
              let index = arguments.firstIndex(of: argument),
              index + 1 < arguments.count
        else { return nil }
        let value = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// The share the extension would have queued for `title`: a web page, the address in its notes.
    nonisolated static func sharePayloadTask(title: String) -> SharedTaskData {
        SharedTaskData(title: title, description: sharePayloadURL)
    }

    nonisolated static let sharePayloadURL = "https://example.com/shared-from-safari"

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
