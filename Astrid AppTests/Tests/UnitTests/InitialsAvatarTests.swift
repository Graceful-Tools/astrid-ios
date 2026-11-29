//  InitialsAvatarTests.swift
//  ADEV-426: "Initials fallback strays: accent-text, not .white; AccountSettings tint (core DS38)".
//  The tree-wide half (no initials drawn in .white) is the `initials-in-accent-text` source
//  contract; this holds the shared view to DS38's two tokens.

import SwiftUI
import XCTest
@testable import Astrid_App

final class InitialsAvatarTests: XCTestCase {

    func testADEV426_initialsAreAccentTextOnTheAccent() {
        XCTAssertEqual(InitialsAvatar<Circle>.fill, Theme.accent)
        XCTAssertEqual(InitialsAvatar<Circle>.ink, Theme.accentText)
        XCTAssertEqual(InitialsAvatar<Rectangle>.ink, Theme.accentText, "every shape, the same ink")
    }
}
