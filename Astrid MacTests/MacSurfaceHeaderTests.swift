//  MacSurfaceHeaderTests.swift
//  ADEV-958: the Mac title bar draws astrid-core's `surfaceHeader` controls (core ADEV-945) in
//  core's order — picker (viewSwitch), then sort and filter (funnel), then the gear (gear) — each
//  as the Mac's own control.

#if os(macOS)
import AstridCore
import XCTest
@testable import Astrid_Mac

final class MacSurfaceHeaderTests: XCTestCase {

    func testADEV958_eachTitleBarControlStandsInForACoreControl() {
        XCTAssertEqual(MacListChrome.TitleBarControl.modePicker.coreSlot, .viewSwitch)
        XCTAssertEqual(MacListChrome.TitleBarControl.projectView.coreSlot, .viewSwitch)
        XCTAssertEqual(MacListChrome.TitleBarControl.sort.coreSlot, .funnel)
        XCTAssertEqual(MacListChrome.TitleBarControl.myTasksFilter.coreSlot, .funnel)
        XCTAssertEqual(MacListChrome.TitleBarControl.listSettings.coreSlot, .gear)
    }

    func testADEV958_theTitleBarIsInCoresOrder() {
        let given: [MacListChrome.TitleBarControl] = [.listSettings, .myTasksFilter, .sort]
        XCTAssertEqual(SurfaceHeaderPlan.arrange(given.map { (slot: $0.coreSlot, control: $0) }),
                       [.myTasksFilter, .sort, .listSettings],
                       "funnel before gear; two on one slot keep the order given")
        XCTAssertEqual(MacListChrome.titleBarGroups(showsModePicker: true, hasSelection: true,
                                                    isRealList: true, isMyTasks: false, isListMode: true),
                       [[.modePicker], [.sort, .listSettings]])
    }
}
#endif
