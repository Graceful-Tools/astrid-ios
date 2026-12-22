//  AstridMacApp.swift
//  Astrid for Mac — app shell skeleton (M0)
//
//  macOS entry point. Replaces the iOS `WindowGroup → MainTabView` shell (AstridApp.swift)
//  with a Mac-native scene graph. Business/feature views are REUSED from the shared source;
//  only the container and chrome are new. Wire the shared app-state / service objects here
//  the same way AstridApp.swift injects them on iOS (see the TODOs).
//
//  Guarded by `#if os(macOS)` so it is inert if ever compiled for iOS (avoids a second @main).
//  Compiled only into the `Astrid Mac` target.

#if os(macOS)
import SwiftUI

@main
struct AstridMacApp: App {

    /// Exists so a reopen can rebuild the main window (task 39470057). With a MenuBarExtra the
    /// app keeps running after its last window closes, and without this every subsequent Dock
    /// click does nothing at all.
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate

    init() {
        // Under XCTest the app is the unit-test host; skip launch side-effects entirely (Task 90fa7975).
        guard !MacRuntime.isRunningTests else { return }
        // Make remote feature flags eligible to refresh this launch (mirrors AstridApp.swift).
        // Without this, refreshIfStale short-circuits and the Mac never honors remote rollouts.
        FeatureFlagService.recordAppLaunch()
    }

    // Under XCTest, keep every scene's CONTENT inert (SceneBuilder can't take control flow, so we
    // gate at the view level). This makes the unit-test host launch fast + reliable instead of
    // spinning up the auth gate / menu-bar / quick-add UI, which made the CLI/CI suite hang (90fa7975).
    private var underTest: Bool { MacRuntime.isRunningTests }

    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // Captured before any window exists, so a launch that restores none can still open one
        // (`MacReopen.ensureMainWindowAtLaunch`). The window's own `onAppear` captures it again.
        let _ = MacReopen.captureOpenWindow(openWindow)

        // Main window: auth gate → sign-in when signed out, shell when signed in.
        WindowGroup(id: "main") {
            if underTest {
                Color.clear.frame(width: 1, height: 1)
            } else {
                #if DEBUG
                // The parity check's desktop web (ADEV-1018): the web app in this window, at the
                // size the native captures use. Debug and UI-test runs only, as on iOS.
                if let check = WebKeyboardCheck.configuration(arguments: ProcessInfo.processInfo.arguments,
                                                              cookie: UITestSession.injectedCookie,
                                                              serverBaseURL: Constants.API.baseURL) {
                    WebKeyboardCheckView(configuration: check)
                        .onAppear { Self.normalizeWindowForUITestingIfNeeded(underTitleBar: true) }
                } else {
                    mainWindow
                }
                #else
                mainWindow
                #endif
            }
        }
        .commands { AstridCommands() }              // full menu bar (M1)

        // Menu-bar extra: glanceable tasks + quick add (v1.1).
        MenuBarExtra(Brand.appName, systemImage: "checklist") {
            if !underTest { MacMenuBarView().macTextScaleRoot() }
        }
        .menuBarExtraStyle(.window)

        // ⌘, Settings — native Mac settings wired to the shared settings services.
        Settings {
            if !underTest { MacSettingsView().macTextScaleRoot() }
        }

        // Global quick-entry target window (M0 de-risk / M2).
        Window("Quick Add", id: QuickEntryHotKeyController.windowID) {
            if !underTest { QuickEntryView().macTextScaleRoot() }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        // Tear-off: open a single task in its own window (v1.1).
        WindowGroup(id: "task", for: String.self) { $taskId in
            if !underTest { MacTaskWindowView(taskId: taskId).macTextScaleRoot().macIconOnlyToolbar() }
        }
    }

    private var mainWindow: some View {
        MacAuthGateView()
            .macTextScaleRoot()
            // The same card as iOS, from the same file (AITD-383) — so an update cannot
            // be described one way on the phone and another on the desktop.
            .appUpdateReminder()
            // "What is it waiting for?" when a move into Waiting needs a condition (AITD-631).
            .waitingConditionPrompt()
            .onAppear { Self.normalizeWindowForUITestingIfNeeded() }
            // Capture `openWindow` while a window exists — at reopen time there is no
            // view left to read it from, which is exactly the bug (task 39470057).
            .onAppear { MacReopen.captureOpenWindow(openWindow) }
            .macIconOnlyToolbar()           // no Icon and Text menu (AITD-510)
    }

    /// UI tests restore whatever windows the last run saved; extra ones are closed
    /// (`MacUITestWindows`). The main window's saved frame can be TALLER than the screen, leaving
    /// bottom UI (quick-add) off-screen and "not hittable". Clamp the main window to the visible screen and bring it
    /// frontmost so XCUITest coordinates are always on-screen. `underTitleBar` lets the content
    /// reach the window's top edge, where the parity check's web page draws (ADEV-1018).
    private static func normalizeWindowForUITestingIfNeeded(underTitleBar: Bool = false) {
        guard MacUITestArgs.isUITesting else { return }
        DispatchQueue.main.async {
            MacUITestWindows.closeWindowsRestoredFromAnEarlierRun()
            guard let win = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else { return }
            if underTitleBar {
                win.styleMask.insert(.fullSizeContentView)
                win.titlebarAppearsTransparent = true
                win.titleVisibility = .hidden
            }
            let vis = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            let w = min(1100, vis.width), h = min(760, vis.height)
            win.setFrame(NSRect(x: vis.midX - w / 2, y: vis.midY - h / 2, width: w, height: h),
                         display: true)
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        }
    }
}
#endif
