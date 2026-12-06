//  MacWindowEvidence.swift
//  Screenshots a Mac UI test may keep: the app's window, never the whole screen.
//
//  On macOS a full-screen capture (`XCUIScreen.main.screenshot()`, `XCUIApplication().screenshot()`)
//  shows the desktop of whoever runs the suite, so it could never be attached to a task as
//  evidence (2026-12-06). This is the one way the Mac UI tests take a picture, and
//  `check:contracts` (`mac-ui-tests-capture-the-window`) keeps it that way.

import XCTest

enum MacWindowEvidence {
    /// The element's own pixels (a window or a view in it). With no such element on screen the
    /// attachment says so in words rather than falling back to the whole screen.
    @MainActor
    static func attachment(of element: XCUIElement, name: String) -> XCTAttachment {
        let shot = element.exists
            ? XCTAttachment(screenshot: element.screenshot())
            : XCTAttachment(string: "No window to capture for \(name); the whole screen is never captured.")
        shot.name = name
        shot.lifetime = .keepAlways
        return shot
    }

    /// The app's front window.
    @MainActor
    static func attachment(of app: XCUIApplication, name: String) -> XCTAttachment {
        attachment(of: app.windows.firstMatch, name: name)
    }
}
