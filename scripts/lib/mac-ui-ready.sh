#!/bin/bash
# Can this Mac run a UI test right now? Sourced by `run-mac-tests.sh --ui` and `parity-check.sh`.
#
# `mac_ui_ready` returns 0 when it can. Otherwise it sets MAC_UI_NOT_READY to the reason and
# returns 1 (developer mode is off) or 3 (the screen is locked).

mac_ui_ready() {
    MAC_UI_NOT_READY=""
    # Developer mode off: every runner attach needs an interactive admin authentication, which
    # a non-interactive run cannot answer — it surfaces as LocalAuthentication Code=-4.
    if ! DevToolsSecurity -status 2>/dev/null | grep -q enabled; then
        MAC_UI_NOT_READY="developer mode is off, so the UI-test runner cannot start. Fix (needs your password, once per machine): sudo DevToolsSecurity -enable"
        return 1
    fi
    # A locked screen shields every window: the app launches but never reaches the foreground,
    # and XCUITest fails launch() with "Failed to activate application" (AITD-530).
    if ioreg -n Root -d1 -a 2>/dev/null | plutil -extract IOConsoleUsers xml1 -o - - 2>/dev/null \
         | grep -A1 CGSSessionScreenIsLocked | grep -q "<true/>"; then
        MAC_UI_NOT_READY="the screen is locked, so the Mac app cannot reach the foreground. Unlock it and re-run."
        return 3
    fi
    return 0
}
