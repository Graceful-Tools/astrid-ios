//  MacListSettingsFilteringTests.swift
//  ADEV-702 — the list settings button shows "filters are on" as a list and as a board. The board
//  follows the list's filters (core ADEV-695) but decides completion itself.

import XCTest
@testable import Astrid_Mac

final class MacListSettingsFilteringTests: XCTestCase {

    func testADEV702_gearUntilAFilterHidesTasks() {
        let plain = TaskList(id: "l", name: "List")
        XCTAssertEqual(MacListSettingsButton.symbol(for: plain, onBoard: true), MacListSettingsButton.symbol)

        var filtered = plain
        filtered.filterPriority = "3"
        XCTAssertEqual(MacListSettingsButton.symbol(for: filtered, onBoard: true),
                       MacListSettingsButton.filteringSymbol)
        XCTAssertEqual(MacListSettingsButton.symbol(for: filtered, onBoard: false),
                       MacListSettingsButton.filteringSymbol)
    }

    func testADEV702_completionFilterShowsOnlyOnTheList() {
        var list = TaskList(id: "l", name: "List")
        list.filterCompletion = "incomplete"
        XCTAssertEqual(MacListSettingsButton.symbol(for: list, onBoard: false), MacListSettingsButton.filteringSymbol)
        XCTAssertEqual(MacListSettingsButton.symbol(for: list, onBoard: true), MacListSettingsButton.symbol)
    }
}
