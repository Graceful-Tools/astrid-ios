//  DetailPanelOpenSlideTests.swift
//  Regression guard for ADEV-862 — "[ipad] task details open then shifts distance of the arrow.
//  not sure if this is need could open in the right location including the arrow without the shift".
//
//  The iPad panel's open transition slid it in from twice the arrow's width away (AITD-607), so it
//  appeared beside the row or card and then moved into place. It now opens where it belongs, arrow
//  and all, and only fades in.

import XCTest
@testable import Astrid_App

final class DetailPanelOpenSlideTests: XCTestCase {

    func testADEV862_listPanelOpensInPlace() {
        XCTAssertEqual(DetailPanelChrome.panelOpenSlide(side: .trailing), 0)
    }

    func testADEV862_leadingCalloutOpensInPlace() {
        XCTAssertEqual(DetailPanelChrome.panelOpenSlide(side: .leading), 0)
    }
}
