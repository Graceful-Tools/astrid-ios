//  WebKeyboardCheckTests.swift
//  The launch configuration of the debug-only web view `npm run keyboard:check` drives (ADEV-984).
//
//  The check loads the WEB app inside this app's WKWebView, signed in with a minted session
//  cookie, so the web's inputs meet the real software keyboard on an iPad and an iPhone. What is
//  pinned here is the part that decides whether that view appears at all and what it may load:
//  only under the UI-test flag, only with a cookie it was handed, only on the server in use.

import JavaScriptCore
import SwiftUI
import XCTest
@testable import Astrid_App

final class WebKeyboardCheckTests: XCTestCase {

    private let server = "https://www.astrid.cc"
    private let cookie = "__Secure-next-auth.session-token=abc.def=="

    private func configuration(_ arguments: [String],
                               cookie: String? = "__Secure-next-auth.session-token=abc.def==",
                               server: String = "https://www.astrid.cc") -> WebKeyboardCheck.Configuration? {
        WebKeyboardCheck.configuration(arguments: arguments, cookie: cookie, serverBaseURL: server)
    }

    func testADEV984_aPathLoadsOnTheServerInUseWithTheCookieSet() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/lists/abc?task=t1"]))
        XCTAssertEqual(check.url.absoluteString, "https://www.astrid.cc/lists/abc?task=t1")
        XCTAssertEqual(check.cookieName, "__Secure-next-auth.session-token")
        // A JWT value can end in `=`; only the first one separates name from value.
        XCTAssertEqual(check.cookieValue, "abc.def==")
        XCTAssertEqual(check.cookieDomain, "www.astrid.cc")
        XCTAssertTrue(check.cookieIsSecure)

        let httpCookie = try XCTUnwrap(check.httpCookie)
        XCTAssertEqual(httpCookie.name, "__Secure-next-auth.session-token")
        XCTAssertEqual(httpCookie.value, "abc.def==")
        XCTAssertEqual(httpCookie.domain, "www.astrid.cc")
        XCTAssertEqual(httpCookie.path, "/")
        XCTAssertTrue(httpCookie.isSecure)
    }

    func testADEV984_aFullURLOnTheServerIsAccepted() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument,
                                                 "https://WWW.astrid.cc/lists/abc"]))
        XCTAssertEqual(check.url.path, "/lists/abc")
    }

    func testADEV984_refusesAHostOtherThanTheServerInUse() {
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "https://evil.example.com/lists/abc"]))
        // Same host, other scheme: the cookie is Secure and must not be offered over http.
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "http://www.astrid.cc/lists/abc"]))
        // A protocol-relative path is another host.
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "//evil.example.com/x"]))
    }

    func testADEV984_aLocalServerIsAllowedOverHTTPWithAnInsecureCookie() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"],
                                                cookie: "next-auth.session-token=xyz",
                                                server: "http://localhost:3000"))
        XCTAssertEqual(check.url.absoluteString, "http://localhost:3000/")
        XCTAssertEqual(check.cookieDomain, "localhost")
        XCTAssertFalse(check.cookieIsSecure)
    }

    func testADEV984_onlyUnderTheUITestFlag() {
        XCTAssertNil(configuration([WebKeyboardCheck.urlArgument, "/lists/abc"]))
    }

    func testADEV984_needsAURLAndACookie() {
        XCTAssertNil(configuration(["-uiTesting"]))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument]))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "  "]))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"], cookie: nil))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"], cookie: "no-equals-sign"))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"], cookie: "=value"))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"], cookie: "name="))
    }

    func testADEV984_navigationStaysOnTheServer() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"]))
        XCTAssertTrue(check.allowsNavigation(to: URL(string: "https://www.astrid.cc/auth/signin")))
        XCTAssertTrue(check.allowsNavigation(to: URL(string: "about:blank")))
        XCTAssertFalse(check.allowsNavigation(to: URL(string: "https://accounts.example.com/")))
        XCTAssertFalse(check.allowsNavigation(to: URL(string: "http://www.astrid.cc/")))
        XCTAssertFalse(check.allowsNavigation(to: nil))
    }

    /// The first live run (2026-12-20) showed a blank page on every input: production redirected
    /// between www.astrid.cc and astrid.cc, the check refused it, and WebKit reported 102.
    func testADEV984_theBareHostAndItsWwwTwinAreOneSite() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"]))
        XCTAssertTrue(check.allowsNavigation(to: URL(string: "https://astrid.cc/lists/abc")))
        XCTAssertFalse(check.allowsNavigation(to: URL(string: "http://astrid.cc/")))
        XCTAssertFalse(check.allowsNavigation(to: URL(string: "https://evilastrid.cc/")))
        XCTAssertFalse(check.allowsNavigation(to: URL(string: "https://www.example.com/")))

        let bare = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"],
                                               server: "https://astrid.cc"))
        XCTAssertTrue(bare.allowsNavigation(to: URL(string: "https://www.astrid.cc/lists/abc")))
    }

    func testADEV984_theSessionCookieIsSetOnBothHosts() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"]))
        XCTAssertEqual(check.twinHttpCookie?.domain, "astrid.cc")
        XCTAssertEqual(check.twinHttpCookie?.value, check.httpCookie?.value)

        let bare = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"],
                                               server: "https://astrid.cc"))
        XCTAssertEqual(bare.twinHttpCookie?.domain, "www.astrid.cc")

        let local = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"],
                                                server: "http://localhost:3000"))
        XCTAssertNil(local.twinHttpCookie)
    }

    // MARK: - Is the focused field inside the visual viewport?

    /// The second live run (2026-12-20) failed the message composer on its AX frame (y=629 vs keys
    /// at y=590) while the screenshot showed the field above the keyboard: WebKit's AX frames do
    /// not follow the page when the keyboard scrolls it. The page's own visual viewport does.
    func testADEV984_aFieldInsideTheVisualViewportIsVisible() {
        let reading: [String: Any] = ["focused": true, "top": 427.0, "bottom": 467.0,
                                      "viewTop": 120.0, "viewHeight": 400.0]
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(reading), "visible: field 427–467, viewport 120–520")
    }

    func testADEV984_aFieldBelowOrAboveTheVisualViewportIsHidden() {
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(["focused": true, "top": 600, "bottom": 640,
                                                         "viewTop": 0, "viewHeight": 400]),
                       "hidden: field 600–640, viewport 0–400")
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(["focused": true, "top": -50, "bottom": -10,
                                                         "viewTop": 0, "viewHeight": 400]),
                       "hidden: field -50–-10, viewport 0–400")
    }

    /// The third live run: the iPhone quick add showed its text, its last 7 px under the bar.
    func testADEV984_aFieldWhoseBottomEdgeIsUnderTheKeysIsVisibleAndSaysBy() {
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(["focused": true, "top": 631, "bottom": 677,
                                                         "viewTop": 1, "viewHeight": 669, "text": "Kbcheck"]),
                       "visible: field 631–677, viewport 1–670, bottom 7 px under the keys text \"Kbcheck\"")
        // Its middle under the keys is hidden.
        XCTAssertTrue(WebKeyboardCheck.viewportVerdict(["focused": true, "top": 640, "bottom": 720,
                                                        "viewTop": 0, "viewHeight": 670]).hasPrefix("hidden"))
    }

    /// A textarea taller than what the keyboard leaves counts as visible when its top line is.
    func testADEV984_aFieldTallerThanTheViewportNeedsOnlyItsTopInside() {
        XCTAssertTrue(WebKeyboardCheck.viewportVerdict(["focused": true, "top": 10, "bottom": 900,
                                                        "viewTop": 0, "viewHeight": 400]).hasPrefix("visible"))
    }

    /// The iPad run typed into the comment composer, and WebKit's AX tree showed the text in no
    /// field: the page says what the focused field holds.
    func testADEV984_theVerdictSaysWhatTheFieldHolds() {
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(["focused": true, "top": 10, "bottom": 50,
                                                         "viewTop": 0, "viewHeight": 400, "text": "Kbcheck"]),
                       "visible: field 10–50, viewport 0–400 text \"Kbcheck\"")
    }

    /// The third live run: the board's Doing column was on screen and its AX frame said x=464 on
    /// a 402 pt phone, so the test paged straight past it.
    func testADEV984_theWatchedTextSaysWhereItReallyIs() {
        let card: [String: Any] = ["left": 20.0, "right": 380.0, "top": 284.0, "bottom": 343.0, "visible": true]
        XCTAssertEqual(WebKeyboardCheck.watchVerdict(["focused": false, "watch": card]),
                       "watch visible: x 20–380, y 284–343")
        var hidden = card
        hidden["visible"] = false
        hidden["left"] = 406.0
        hidden["right"] = 768.0
        XCTAssertEqual(WebKeyboardCheck.watchVerdict(["focused": false, "watch": hidden]),
                       "watch hidden: x 406–768, y 284–343")
        XCTAssertEqual(WebKeyboardCheck.watchVerdict(["focused": false, "watch": NSNull()]), "watch not found")
        XCTAssertEqual(WebKeyboardCheck.watchVerdict(["focused": false]), "watch not found")
    }

    func testADEV984_theWatchSaysWhetherTheFocusedFieldIsInItsColumn() {
        let card: [String: Any] = ["left": 20.0, "right": 380.0, "top": 284.0, "bottom": 343.0, "visible": true]
        XCTAssertTrue(WebKeyboardCheck.watchVerdict(["focused": true, "left": 78.0, "right": 318.0, "watch": card])
            .hasSuffix(", field in its column"))
        XCTAssertTrue(WebKeyboardCheck.watchVerdict(["focused": true, "left": 464.0, "right": 704.0, "watch": card])
            .hasSuffix(", field in another column"))
    }

    func testADEV984_theWatchArgumentReachesTheScriptAsAStringLiteral() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/",
                                                 WebKeyboardCheck.watchArgument, "Board \"doing\" card"]))
        XCTAssertEqual(check.watch, "Board \"doing\" card")
        XCTAssertTrue(WebKeyboardCheck.viewportScript(watch: check.watch)
            .contains(#"var WATCH = "Board \"doing\" card";"#))
        XCTAssertTrue(WebKeyboardCheck.viewportScript(watch: nil).contains("var WATCH = null;"))
        XCTAssertNil(try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"])).watch)
    }

    // MARK: - The parity check's full-bleed page (ADEV-1018)

    /// `npm run parity:check` puts the web beside the native app at the same size. The check's
    /// status lines sit above the page, which pushes it down and cuts it short, so every
    /// capture would differ from the app by the lines alone. Full bleed keeps the lines (the
    /// tests read them) but puts them behind the page.
    func testADEV1018_fullBleedOnlyWhenAsked() throws {
        let plain = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"]))
        XCTAssertFalse(plain.fullBleed)
        let parity = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/",
                                                  WebKeyboardCheck.fullBleedArgument]))
        XCTAssertTrue(parity.fullBleed)
        // The flag alone never turns the web view on.
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.fullBleedArgument]))
    }

    /// Full bleed used to stop at the safe areas, so the status bar and home indicator strips
    /// stayed the hosting view's white in every theme, while the native app draws its theme
    /// there. The page's web view now reaches under them, as Safari's does, and fills them with
    /// the page's own background. The keyboard check's ordinary layout keeps them.
    func testADEV1018_fullBleedDrawsUnderTheSafeAreas() throws {
        let plain = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"]))
        XCTAssertFalse(plain.drawsUnderSafeAreas)
        XCTAssertEqual(plain.ignoredSafeAreaRegions, .keyboard)
        let parity = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/",
                                                  WebKeyboardCheck.fullBleedArgument]))
        XCTAssertTrue(parity.drawsUnderSafeAreas)
        XCTAssertEqual(parity.ignoredSafeAreaRegions, .all)
    }

    func testADEV1018_theFullBleedArgumentMatchesTheUITests() {
        // WebParityCaptureUITests passes this literal; the two must not drift.
        XCTAssertEqual(WebKeyboardCheck.fullBleedArgument, "-keyboardCheckFullBleed")
    }

    func testADEV1018_themeOnlyWhenAskedAndOnlyAKnownOne() throws {
        let plain = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/"]))
        XCTAssertNil(plain.theme)
        XCTAssertNil(WebKeyboardCheck.themeScript(plain.theme))
        for theme in ["ocean", "light", "dark"] {
            let themed = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/",
                                                      WebKeyboardCheck.themeArgument, theme]))
            XCTAssertEqual(themed.theme, theme)
        }
        // Anything else is dropped, never written into the page.
        let odd = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/",
                                               WebKeyboardCheck.themeArgument, "'); alert(1); ('"]))
        XCTAssertNil(odd.theme)
    }

    func testADEV1018_themeScriptSetsTheWebsStoredTheme() throws {
        // The web reads `astrid-theme` from localStorage on mount (astrid-web contexts/theme-context.tsx).
        let script = try XCTUnwrap(WebKeyboardCheck.themeScript("dark"))
        XCTAssertTrue(script.contains("localStorage.setItem(\"astrid-theme\", \"dark\")"), script)
    }

    func testADEV1018_theThemeArgumentMatchesTheUITests() {
        XCTAssertEqual(WebKeyboardCheck.themeArgument, "-keyboardCheckTheme")
    }

    /// On macOS a bare value after a flag can be taken for a file to open, and the app launches
    /// with no window (`MacUITestArgs`). So the Mac capture passes `-flag=value`; both forms read.
    func testADEV1018_theSingleTokenFormReadsTheSame() throws {
        let one = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument + "=/lists/a?task=b",
                                               WebKeyboardCheck.themeArgument + "=dark",
                                               WebKeyboardCheck.fullBleedArgument]))
        let two = try XCTUnwrap(configuration(["-uiTesting", WebKeyboardCheck.urlArgument, "/lists/a?task=b",
                                               WebKeyboardCheck.themeArgument, "dark",
                                               WebKeyboardCheck.fullBleedArgument]))
        XCTAssertEqual(one, two)
        XCTAssertEqual(one.url.absoluteString, "https://www.astrid.cc/lists/a?task=b")
        XCTAssertEqual(one.theme, "dark")
        // The same refusals.
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument + "="]))
        XCTAssertNil(configuration(["-uiTesting", WebKeyboardCheck.urlArgument + "=//evil.example.com/x"]))
    }

    // MARK: - The page script, once the keyboard has scrolled the page (ADEV-1122)

    /// What the script posts for a focused field and a watched text at these client rects, with
    /// the scroll offsets WebKit reported.
    private func report(fieldTop: Double, fieldBottom: Double, watchTop: Double, watchBottom: Double,
                        scrollY: Double, pageTop: Double, offsetTop: Double, height: Double) throws -> [String: Any] {
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail("page script: \(error?.toString() ?? "nil")") }
        context.evaluateScript("""
            var posted = null;
            function box(top, bottom, parent) {
              return { parentElement: parent, value: 'Kbcheck',
                       getBoundingClientRect: function () {
                         return { left: 20, right: 300, top: top, bottom: bottom, width: 280, height: bottom - top }; } };
            }
            var window = { scrollX: 0, scrollY: \(scrollY),
              visualViewport: { offsetLeft: 0, offsetTop: \(offsetTop), pageLeft: 0, pageTop: \(pageTop),
                                width: 402, height: \(height), addEventListener: function () {} },
              webkit: { messageHandlers: { keyboardCheck: { postMessage: function (m) { posted = m; } } } } };
            var nodes = [{ nodeValue: 'Watched', parentElement: box(\(watchTop), \(watchBottom), null) }];
            var document = { body: {}, documentElement: {}, activeElement: box(\(fieldTop), \(fieldBottom), null),
              addEventListener: function () {},
              createTreeWalker: function () { var i = 0; return { nextNode: function () { return nodes[i++] || null; } }; } };
            var NodeFilter = { SHOW_TEXT: 4 };
            function setTimeout(f) {}
            function setInterval(f) { f(); }
            """)
        context.evaluateScript(WebKeyboardCheck.viewportScript(watch: "Watched"))
        return try XCTUnwrap(context.objectForKeyedSubscript("posted")?.toDictionary() as? [String: Any])
    }

    /// Measured on an iPhone 17 simulator, iOS 27.2: with the comment composer shown just above
    /// the keyboard, WebKit gave the 362 px the keyboard scrolled the page as `scrollY` AND as
    /// `offsetTop`. Client rects already leave out `scrollY`, so taking `offsetTop` off as well
    /// counted it twice and called every field on the phone hidden.
    func testADEV1122_aFieldAboveTheKeysIsVisibleAfterTheKeyboardScrolledThePage() throws {
        let body = try report(fieldTop: 249, fieldBottom: 285, watchTop: 120, watchBottom: 150,
                              scrollY: 362, pageTop: 362, offsetTop: 362, height: 312)
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(body), "visible: field 249–285, viewport 0–312 text \"Kbcheck\"")
        XCTAssertEqual(WebKeyboardCheck.watchVerdict(body), "watch visible: x 20–300, y 120–150, field in its column")
    }

    func testADEV1122_aFieldUnderTheKeysIsStillHiddenAfterThePageScrolled() throws {
        let body = try report(fieldTop: 600, fieldBottom: 640, watchTop: 500, watchBottom: 530,
                              scrollY: 362, pageTop: 362, offsetTop: 362, height: 312)
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(body), "hidden: field 600–640, viewport 0–312 text \"Kbcheck\"")
        XCTAssertTrue(WebKeyboardCheck.watchVerdict(body).hasPrefix("watch hidden: x 20–300, y 500–530"))
    }

    /// A visual viewport moved inside an unscrolled page (a pinch zoom) still counts.
    func testADEV1122_anOffsetViewportOnAnUnscrolledPageCountsOnce() throws {
        let body = try report(fieldTop: 249, fieldBottom: 285, watchTop: 120, watchBottom: 150,
                              scrollY: 0, pageTop: 200, offsetTop: 200, height: 312)
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(body), "visible: field 249–285, viewport 200–512 text \"Kbcheck\"")
        XCTAssertTrue(WebKeyboardCheck.watchVerdict(body).hasPrefix("watch hidden: x 20–300, y -80–-50"))
    }

    /// Measured on an iPad simulator, iOS 27.2: `innerHeight` reads 811 during the keyboard's own
    /// event and 1128 just after, with no event to say so. Both readings have to be in the log.
    func testADEV1671_theRecorderKeepsAValueThatChangesBetweenEvents() throws {
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail("page script: \(error?.toString() ?? "nil")") }
        context.evaluateScript("""
            var posted = [], page = {}, viewport = {}, poll = null, clock = 0;
            var performance = { now: function () { return clock; } };
            var navigator = { userAgent: 'UA', platform: 'MacIntel', maxTouchPoints: 5 };
            var window = { innerHeight: 1128, scrollY: 0, addEventListener: function () {},
              visualViewport: { height: 1128, offsetTop: 0, pageTop: 0, scale: 1,
                                addEventListener: function (name, f) { viewport[name] = f; } },
              webkit: { messageHandlers: { \(WebKeyboardCheck.viewportHandler): { postMessage: function (m) { posted.push(m); } } } } };
            var document = { documentElement: { clientHeight: 1128 }, querySelector: function () { return null; },
              addEventListener: function (name, f) { page[name] = f; } };
            function getComputedStyle() { return { getPropertyValue: function () { return '0px'; } }; }
            function setInterval(f) { poll = f; }
            """)
        context.evaluateScript(WebKeyboardCheck.metricsScript)
        context.evaluateScript("""
            poll();
            var before = posted.length;
            page.focusin();
            clock = 300; window.innerHeight = 811; window.visualViewport.height = 811; viewport.scroll();
            clock = 400; window.innerHeight = 1128; poll();
            clock = 500; poll();
            """)
        XCTAssertEqual(context.objectForKeyedSubscript("before")?.toInt32(), 0, "nothing before a field has focus")
        let last = try XCTUnwrap((context.objectForKeyedSubscript("posted")?.toArray() as? [[String: Any]])?.last)
        let metrics = try XCTUnwrap(WebKeyboardCheck.pageMetrics(last))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(metrics.utf8)) as? [String: Any])
        let log = try XCTUnwrap(body["log"] as? [[String: Any]])
        XCTAssertEqual(log.compactMap { $0["why"] as? String }, ["focusin", "vv.scroll", "poll"], "an unchanged poll adds nothing")
        XCTAssertEqual(log.compactMap { ($0["now"] as? [String: Any])?["innerHeight"] as? Int }, [1128, 811, 1128])
        XCTAssertEqual(log.compactMap { $0["t"] as? Int }, [0, 300, 400])
        XCTAssertNil(WebKeyboardCheck.pageMetrics(["focused": true]), "a viewport report is not a measurement")
    }

    /// A crashed page only says it couldn't load, so the script posts the error behind it.
    func testADEV1018_thePagesOwnErrorsArePosted() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var posted = [], listeners = {}, logged = 0;
        var window = { addEventListener: function (name, f) { listeners[name] = f; },
                       webkit: { messageHandlers: { \(WebKeyboardCheck.viewportHandler): { postMessage: function (m) { posted.push(m); } } } } };
        var console = { error: function () { logged += 1; } };
        """)
        context.evaluateScript(WebKeyboardCheck.errorScript)
        context.evaluateScript("""
        console.error('React caught', new TypeError('list is undefined'));
        listeners.error({ error: new Error('thrown') });
        listeners.unhandledrejection({ reason: 'refused' });
        """)
        let posted = try XCTUnwrap(context.objectForKeyedSubscript("posted")?.toArray())
        let errors = posted.compactMap { WebKeyboardCheck.pageError($0) }
        XCTAssertEqual(errors.count, 3)
        XCTAssertTrue(errors[0].hasPrefix("console.error: React caught TypeError: list is undefined"), errors[0])
        XCTAssertTrue(errors[1].hasPrefix("error: Error: thrown"), errors[1])
        XCTAssertEqual(errors[2], "rejection: refused")
        XCTAssertEqual(context.objectForKeyedSubscript("logged")?.toInt32(), 1, "the page's own console still gets it")
        XCTAssertNil(WebKeyboardCheck.pageError(["focused": false]))
    }

    func testADEV1018_theNewestErrorsAreKept() {
        let kept = (1...6).reduce(into: [String]()) { $0 = WebKeyboardCheck.appending("e\($1)", to: $0) }
        XCTAssertEqual(kept, ["e3", "e4", "e5", "e6"])
    }

    func testADEV984_noFocusedFieldSaysSo() {
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(["focused": false]), "no field focused")
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict("garbage"), "no field focused")
    }
}
