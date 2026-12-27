import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-958 / ADEV-997: the list and project headers draw astrid-core's `surfaceHeader` controls
/// (core ADEV-945) in core's order, each as the control iOS already has. Since ADEV-997 core's rule
/// is iOS's header, so core decides which show: these tests are iOS's header, asked through core.
final class SurfaceHeaderPlanTests: XCTestCase {

    // MARK: core's order

    func testADEV997_everyCoreAnswerIsInTheOneSlotOrder() {
        let requests: [SurfaceHeaderRequest] = [
            .init(surface: .list, view: .board, width: .compact, canManage: true, chatPaneHidden: true, hasBoard: true),
            .init(surface: .list, view: .board, canManage: true, hasBoard: true),
            .init(surface: .list, featured: true),
            .init(surface: .project, view: .board, canManage: true),
            .init(surface: .systemList, chatPaneHidden: true),
        ]
        for request in requests {
            guard let ids = SurfaceHeaderPlan.offered(request) else { return XCTFail("core answers \(request)") }
            let ranks = ids.map { SurfaceHeaderPlan.slotOrder.firstIndex(of: $0) ?? -1 }
            XCTAssertFalse(ranks.contains(-1), "\(ids) has an id outside the order")
            XCTAssertEqual(ranks, ranks.sorted(), "\(ids)")
        }
    }

    func testADEV958_controlsAreDrawnInCoresOrderWhateverOrderTheyAreGiven() {
        XCTAssertEqual(SurfaceHeaderPlan.arrange([(.gear, "gear"), (.viewSwitch, "switch"), (.funnel, "funnel"),
                                                  (.copy, "copy")]),
                       ["copy", "switch", "funnel", "gear"])
    }

    // MARK: the iOS list header

    private func list(isMyTasks: Bool = false, hasList: Bool = true, featured: Bool = false, isPublic: Bool = false,
                      canOpenSettings: Bool = true, hasBoard: Bool = false, onBoard: Bool = false,
                      pinned: Bool = false, hasMessages: Bool = true) -> [SurfaceHeaderPlan.ListControl] {
        SurfaceHeaderPlan.listHeader(isMyTasks: isMyTasks, hasList: hasList, featured: featured, isPublic: isPublic,
                                     canOpenSettings: canOpenSettings, hasBoard: hasBoard, onBoard: onBoard,
                                     messagesPinnedBeside: pinned, hasMessages: hasMessages)
    }

    /// ADEV-1344: with no messages for this person there is no view to turn to, bar a board.
    func testADEV1344_listHeader_withoutMessagesNothingTurnsToThem() {
        XCTAssertEqual(list(isPublic: true, canOpenSettings: false, hasMessages: false), [])
        XCTAssertEqual(list(isPublic: true, canOpenSettings: false, hasBoard: true, hasMessages: false),
                       [.viewModeRotator], "the board is still there")
    }

    func testADEV997_listHeader_aListIsTheRotatorAndOneSettingsButton() {
        XCTAssertEqual(list(), [.viewModeRotator, .listSettings], "messages not beside: the rotator turns to them")
        XCTAssertEqual(list(pinned: true), [.listSettings], "no board and messages beside: nothing to rotate to")
        XCTAssertEqual(list(hasBoard: true, pinned: true), [.viewModeRotator, .listSettings])
    }

    /// ADEV-1159: an iPad board had a full-screen button that did what the hamburger does.
    func testADEV1159_listHeader_aBoardHasItsListsHeader() {
        for pinned in [true, false] {
            XCTAssertEqual(list(hasBoard: true, onBoard: true, pinned: pinned),
                           list(hasBoard: true, onBoard: false, pinned: pinned))
            XCTAssertEqual(list(hasBoard: true, onBoard: true, pinned: pinned), [.viewModeRotator, .listSettings])
        }
    }

    func testADEV997_listHeader_aFeaturedListOffersCopyAlone() {
        XCTAssertEqual(list(featured: true, isPublic: true, canOpenSettings: false, hasBoard: true), [.copyList])
    }

    func testADEV997_listHeader_aPublicListsPasserByHasTheRotatorAndItsMemberSettingsToo() {
        XCTAssertEqual(list(isPublic: true, canOpenSettings: false), [.viewModeRotator])
        XCTAssertEqual(list(isPublic: true, canOpenSettings: true), [.viewModeRotator, .listSettings])
    }

    func testADEV997_listHeader_myTasksHasItsFilterAndTheRotator() {
        XCTAssertEqual(list(isMyTasks: true, hasList: false), [.viewModeRotator, .myTasksFilter])
        XCTAssertEqual(list(isMyTasks: true, hasList: false, pinned: true), [.myTasksFilter])
    }

    func testADEV997_listHeader_noSettingsBeforeTheListLoads() {
        XCTAssertEqual(list(hasList: false), [.viewModeRotator])
    }

    // MARK: the iOS project header

    func testADEV1159_projectHeader_isTheSwitchThenSortThenTheGearOnABoardToo() {
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: true, onBoard: false, wide: true, settingsOffered: true),
                       [.viewSwitch, .sort, .settings])
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: false, onBoard: true, wide: true, settingsOffered: true),
                       [.viewSwitch, .sort, .settings], "an iPad board; a member keeps the gear")
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: true, onBoard: true, wide: false, settingsOffered: true),
                       [.viewSwitch, .sort, .settings], "an iPhone board")
        XCTAssertEqual(SurfaceHeaderPlan.projectHeader(canManage: true, onBoard: false, wide: true, settingsOffered: false),
                       [.viewSwitch, .sort], "no gear without Project Mode")
    }

    // MARK: no core

    func testADEV997_withoutTheCoreTheHeaderKeepsEveryControlItCouldHave() {
        XCTAssertEqual(SurfaceHeaderPlan.fallback(.init(surface: .list, view: .board)),
                       [.title, .viewSwitch, .gear])
        XCTAssertEqual(SurfaceHeaderPlan.fallback(.init(surface: .list, featured: true)), [.title, .copy])
        XCTAssertEqual(SurfaceHeaderPlan.fallback(.init(surface: .systemList)), [.title, .funnel])
    }
}
