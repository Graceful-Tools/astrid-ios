//  MacSettingsPageTests.swift
//  ADEV-395: "[mac] Project Settings design is horrible … Doesn't respond to font size change,
//  width of the modal is wrong. Use the same design guidelines we use for the list Settings …
//  Let's adapt the web overall settings as a design standard and then apply it to list settings,
//  project settings, etc."

#if os(macOS)
import SwiftUI
import XCTest
@testable import Astrid_Mac

final class MacSettingsPageTests: XCTestCase {

    /// One size for every settings window: Project Settings opened at a fixed 380pt minimum while
    /// List Settings sized itself to the screen.
    func testADEV395_projectSettingsIsSizedLikeListSettings() {
        for screen in [CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900), CGSize(width: 2560, height: 1440)] {
            XCTAssertEqual(MacSettingsLayout.windowSize(screen: screen),
                           MacListChrome.settingsPopoverSize(screen: screen))
        }
        XCTAssertGreaterThan(MacSettingsLayout.windowSize(screen: CGSize(width: 1280, height: 800)).width, 380,
                             "wider than the old 380pt minimum")
    }

    /// Web's settings column (`max-w-2xl`, 42rem): readable, never the window's full width.
    func testADEV395_theColumnIsWebsReadableWidth() {
        XCTAssertEqual(MacSettingsLayout.columnMaxWidth, 672)
    }

    /// The page and its parts build, with text that the Mac text size reaches.
    @MainActor
    func testADEV395_thePageBuildsAtEveryTextSize() {
        for scale in MacTextSize.steps {
            let page = MacSettingsPage(systemImage: "folder", title: "Edit project", subtitle: "Astrid-Dev") {
                MacSettingsCard(systemImage: "pencil", title: "Details", description: "What it is") {
                    MacSettingsField(label: "Name", help: "Shown in the sidebar") { Text("Astrid-Dev") }
                }
            } actions: {
                Button("Save") {}
            }
            .environment(\.macTextScale, scale)
            let host = NSHostingView(rootView: page.frame(width: 640, height: 480))
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
    }

    func testADEV395_theNewLabelIsLocalized() {
        XCTAssertNotEqual(NSLocalizedString("projects.details", comment: ""), "projects.details")
    }

    // MARK: - ADEV-398: step 2, every Mac settings surface on the same cards

    /// The Settings window (⌘,) opened at a fixed 500×380 while List Settings and Edit Project
    /// sized themselves to the screen; now all three are one size.
    func testADEV398_theSettingsWindowIsSizedLikeEverySettingsSurface() {
        for screen in [CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900), CGSize(width: 2560, height: 1440)] {
            XCTAssertEqual(MacSettingsView.size(screen: screen), MacSettingsLayout.windowSize(screen: screen))
            XCTAssertEqual(MacSettingsView.size(screen: screen), MacListChrome.settingsPopoverSize(screen: screen))
        }
    }

    /// A card that destroys or leaves is drawn as one: its own tone, not a plain card.
    func testADEV398_aDangerCardHasItsOwnTone() {
        XCTAssertNotEqual(MacSettingsCardTone.danger, MacSettingsCardTone.standard)
    }

    /// The panels that save as you change them sit in the bare column, at every text size.
    @MainActor
    func testADEV398_theSettingsPanelsBuildAtEveryTextSize() {
        for scale in MacTextSize.steps {
            for panel in [AnyView(MacGeneralSettingsView()), AnyView(MacReminderSettingsView()),
                          AnyView(MacLanguageSettingsView()), AnyView(MacConnectionSettingsView())] {
                let host = NSHostingView(rootView: panel.environment(\.macTextScale, scale).frame(width: 640, height: 480))
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(host.fittingSize.height, 0)
            }
        }
    }

    /// The bare column: no header, no action bar, the same readable width.
    @MainActor
    func testADEV398_theColumnBuildsWithoutHeaderOrActions() {
        let column = MacSettingsColumn {
            MacSettingsCard(title: "Danger Zone", tone: .danger) { Button("Delete") {} }
        }
        let host = NSHostingView(rootView: column.frame(width: 640, height: 480))
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }

    /// List Settings' Admin tab draws its Project card only when it has something in it.
    func testADEV398_theProjectCardShowsOnlyWithSomethingInIt() {
        XCTAssertFalse(MacListAdminTab.showsProjectCard(projectRow: false, goals: false, boardSwitch: false),
                       "Project Mode on but nothing to move, no goals and no board switch: no empty card")
        XCTAssertTrue(MacListAdminTab.showsProjectCard(projectRow: true, goals: false, boardSwitch: false))
        XCTAssertTrue(MacListAdminTab.showsProjectCard(projectRow: false, goals: true, boardSwitch: false))
        XCTAssertTrue(MacListAdminTab.showsProjectCard(projectRow: false, goals: false, boardSwitch: true))
    }

    func testADEV398_theNewLabelIsLocalized() {
        XCTAssertNotEqual(NSLocalizedString("lists.details", comment: ""), "lists.details")
    }

    // MARK: - ADEV-633: "format of accounts in settings is wrong width / color"

    /// The Account tab was the one panel left as a grouped Form pinned at 460pt: a navy strip
    /// down the middle of the Settings window, the window's own grey either side (Jon's
    /// screenshot). On the shared column, its scroll area spans the window like General's.
    @MainActor
    func testADEV633_theAccountTabFillsTheSettingsWindowLikeGeneral() throws {
        let width: CGFloat = 900
        for (name, panel) in [("General", AnyView(MacGeneralSettingsView())), ("Account", AnyView(MacAccountView()))] {
            let host = NSHostingView(rootView: panel.frame(width: width, height: 600))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(Self.firstScrollView(in: host), "\(name) has a scroll area")
            XCTAssertEqual(scroll.convert(scroll.bounds, to: host).width, width, accuracy: 1,
                           "\(name)'s scroll area spans the Settings window, not a fixed strip")
            window.contentView = nil
        }
    }

    private static func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }
}
#endif
