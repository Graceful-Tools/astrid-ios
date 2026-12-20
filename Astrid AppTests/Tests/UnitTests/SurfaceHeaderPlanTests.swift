import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-958: the list and project headers draw astrid-core's `surfaceHeader` controls (core
/// ADEV-945) in core's order, each as the control iOS already has. Where iOS and core disagree,
/// iOS wins; the `divergence` tests pin each difference so a core that moves to iOS's header
/// turns one red, and the Swift exception can go.
final class SurfaceHeaderPlanTests: XCTestCase {

    // MARK: core's order

    func testADEV958_theOrderIsCoresOneOrder() {
        XCTAssertEqual(SurfaceHeaderPlan.slotOrder,
                       [.sidebarToggle, .title, .viewSwitch, .funnel, .gear, .share, .chatToggle])
    }

    func testADEV958_controlsAreDrawnInCoresOrderWhateverOrderTheyAreGiven() {
        XCTAssertEqual(SurfaceHeaderPlan.arrange([(.gear, "gear"), (.viewSwitch, "switch"), (.funnel, "funnel"),
                                                  (.viewSwitch, "fullScreen"), (.title, "copy")]),
                       ["copy", "switch", "fullScreen", "funnel", "gear"])
    }

    // MARK: the iOS list header

    func testADEV958_listHeader_isCopyThenRotatorThenFullScreenThenSettings() {
        XCTAssertEqual(SurfaceHeaderPlan.listHeader(copyList: true, viewModeRotator: true, boardFullScreen: true,
                                                    myTasksFilter: false, listSettings: true),
                       [.copyList, .viewModeRotator, .boardFullScreen, .listSettings])
        XCTAssertEqual(SurfaceHeaderPlan.listHeader(copyList: false, viewModeRotator: true, boardFullScreen: false,
                                                    myTasksFilter: true, listSettings: false),
                       [.viewModeRotator, .myTasksFilter])
    }

    // MARK: the iOS project header — iOS and core agree, so core decides

    func testADEV958_projectHeader_isTheSwitchThenSortThenTheGear() {
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: true, onBoard: false, boardFullScreen: false,
                                                       settingsOffered: true),
                       [.viewSwitch, .sort, .settings])
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: false, onBoard: true, boardFullScreen: true,
                                                       settingsOffered: true),
                       [.viewSwitch, .boardFullScreen, .sort, .settings], "a member keeps the gear")
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: true, onBoard: false, boardFullScreen: false,
                                                       settingsOffered: false),
                       [.viewSwitch, .sort], "no gear without Project Mode")
    }

    // MARK: divergences — iOS wins; each is a core change to make

    private func offered(_ request: SurfaceHeaderRequest) -> [HeaderControl.ID]? {
        SurfaceHeaderPlan.offered(request)
    }

    func testADEV958_divergence_coreSharesFromTheHeaderAndSplitsFunnelFromGear() {
        // iOS draws one settings button and no share here.
        XCTAssertEqual(offered(.init(surface: .list, canManage: true, hasBoard: true)),
                       [.title, .viewSwitch, .funnel, .gear, .share])
        XCTAssertEqual(offered(.init(surface: .project, canManage: true)),
                       [.title, .viewSwitch, .funnel, .gear, .share])
    }

    func testADEV958_divergence_coreOffersMessagesOnlyOnABoard() {
        // iOS's rotator reaches messages from a list without a board too.
        XCTAssertEqual(offered(.init(surface: .list, canManage: true, chatPaneHidden: true)),
                       [.title, .funnel, .gear, .share])
    }

    func testADEV958_divergence_coreGivesAFeaturedListItsTitleAlone() {
        // iOS draws Copy.
        XCTAssertEqual(offered(.init(surface: .list, featured: true)), [.title])
    }

    func testADEV958_divergence_coreGivesAPublicListsMemberNoSettings() {
        // iOS: a member opens List Settings (`ListPermissions.canOpenSettings`), and the rotator
        // reaches messages without a board.
        XCTAssertEqual(offered(.init(surface: .list, canManage: false, public: true, hasBoard: true)),
                       [.title, .viewSwitch])
        XCTAssertEqual(offered(.init(surface: .list, canManage: false, public: true, chatPaneHidden: true)),
                       [.title])
    }
}
