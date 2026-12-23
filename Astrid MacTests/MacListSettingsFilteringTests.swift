//  MacListSettingsFilteringTests.swift
//  ADEV-1165 — the list settings button is the gear as a list and as a board, filtered or not. It
//  swapped to a funnel while filters hid tasks (ADEV-702), so it changed with the view. When the
//  filters count as on is `BoardFollowsListViewTests`' (shared rule).

import AppKit
import XCTest
@testable import Astrid_Mac

final class MacListSettingsFilteringTests: XCTestCase {

    func testADEV1165_theSettingsButtonIsTheSharedGear() {
        XCTAssertEqual(MacListSettingsButton.symbol, "gearshape")
        XCTAssertEqual(MacListSettingsButton.symbol, ListViewFilters.settingsSymbol)
        XCTAssertNotNil(NSImage(systemSymbolName: MacListSettingsButton.symbol, accessibilityDescription: nil))
    }
}
