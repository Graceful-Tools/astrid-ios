//  WebKeyboardCheckTests.swift
//  The launch configuration of the debug-only web view `npm run keyboard:check` drives (ADEV-984).
//
//  The check loads the WEB app inside this app's WKWebView, signed in with a minted session
//  cookie, so the web's inputs meet the real software keyboard on an iPad and an iPhone. What is
//  pinned here is the part that decides whether that view appears at all and what it may load:
//  only under the UI-test flag, only with a cookie it was handed, only on the server in use.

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

    /// A textarea taller than what the keyboard leaves counts as visible when its top line is.
    func testADEV984_aFieldTallerThanTheViewportNeedsOnlyItsTopInside() {
        XCTAssertTrue(WebKeyboardCheck.viewportVerdict(["focused": true, "top": 10, "bottom": 900,
                                                        "viewTop": 0, "viewHeight": 400]).hasPrefix("visible"))
    }

    func testADEV984_noFocusedFieldSaysSo() {
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict(["focused": false]), "no field focused")
        XCTAssertEqual(WebKeyboardCheck.viewportVerdict("garbage"), "no field focused")
    }
}
