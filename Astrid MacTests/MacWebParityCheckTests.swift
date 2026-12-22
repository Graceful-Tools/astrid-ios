//  MacWebParityCheckTests.swift
//  The Debug-only web view `npm run parity:check` shows in the Mac app's window (ADEV-1018).
//
//  The parsing rules are pinned in `WebKeyboardCheckTests` (iOS). What is pinned here is that the
//  Mac app has the web view at all, reads the single-token arguments the Mac capture passes, and
//  shows it only under the UI-test flag with a session it was handed.

import SwiftUI
import XCTest
@testable import Astrid_Mac

final class MacWebParityCheckTests: XCTestCase {

    private func configuration(_ arguments: [String], cookie: String? = "session=abc") -> WebKeyboardCheck.Configuration? {
        WebKeyboardCheck.configuration(arguments: arguments, cookie: cookie, serverBaseURL: "https://www.astrid.cc")
    }

    @MainActor
    func testADEV1018_theMacShowsTheWebFullBleedInTheTheme() throws {
        let check = try XCTUnwrap(configuration(["-uiTesting", "-keyboardCheckURL=/lists/abc",
                                                 "-keyboardCheckTheme=dark", "-keyboardCheckFullBleed"]))
        XCTAssertEqual(check.url.absoluteString, "https://www.astrid.cc/lists/abc")
        XCTAssertEqual(check.theme, "dark")
        XCTAssertEqual(check.ignoredSafeAreaRegions, .all)
        _ = WebKeyboardCheckView(configuration: check)
    }

    func testADEV1018_neverOutsideAUITestOrWithoutASession() {
        XCTAssertNil(configuration(["-keyboardCheckURL=/lists/abc"]))
        XCTAssertNil(configuration(["-uiTesting", "-keyboardCheckURL=/lists/abc"], cookie: nil))
        XCTAssertNil(configuration(["-uiTesting"]))
    }
}
