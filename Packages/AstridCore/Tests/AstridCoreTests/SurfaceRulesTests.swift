import AstridCore
import XCTest

/// ADEV-958: core's `contracts/fixtures/empty-state.json` and `surface-header.json` (core ADEV-945),
/// case by case, through the Swift requests the apps send. A field the Swift side names wrongly,
/// or a default it sends that the core reads differently, answers differently here.
final class SurfaceRulesTests: XCTestCase {

    // MARK: - emptyState

    private func empty(_ request: EmptyStateRequest) throws -> EmptyStateAnswer {
        try CoreRules.emptyState(request)
    }

    private func answer(_ key: String, name: String? = nil, prompt: Bool = true) -> EmptyStateAnswer {
        EmptyStateAnswer(messageKey: key, listName: name, art: "astrid", showAddPrompt: prompt)
    }

    func testADEV958_emptyState_personal_aListOfOneSaysCaptureYourThoughts() throws {
        XCTAssertEqual(try empty(.init(surface: .list, memberCount: 1)), answer("empty.personal"))
    }

    func testADEV958_emptyState_shared_moreThanOneMemberSaysCollaborate() throws {
        XCTAssertEqual(try empty(.init(surface: .list, memberCount: 3)), answer("empty.shared"))
    }

    func testADEV958_emptyState_public_aPublicListSaysSoWhoeverIsOnIt() throws {
        XCTAssertEqual(try empty(.init(surface: .list, public: true, memberCount: 3)), answer("empty.public"))
    }

    func testADEV958_emptyState_public_aViewerWhoCannotAddHasNoPrompt() throws {
        XCTAssertEqual(try empty(.init(surface: .list, public: true, memberCount: 1, canAdd: false)),
                       answer("empty.public", prompt: false))
    }

    func testADEV958_emptyState_featured_browsingToCopyHasNoPrompt() throws {
        XCTAssertEqual(try empty(.init(surface: .list, public: true, memberCount: 1, featured: true)),
                       answer("empty.featured", prompt: false))
    }

    func testADEV958_emptyState_system_eachHasItsOwnLine() throws {
        let cases: [(EmptyStateRequest.SystemList, String)] = [
            (.today, "empty.today"), (.myTasks, "empty.my_tasks"),
            (.assigned, "empty.assigned"), (.notInList, "empty.not_in_list"),
        ]
        for (system, key) in cases {
            XCTAssertEqual(try empty(.init(surface: .list, system: system)), answer(key), "\(system)")
        }
    }

    func testADEV958_emptyState_default_anUnknownListNamesItself() throws {
        XCTAssertEqual(try empty(.init(surface: .list, listName: "Groceries")),
                       answer("empty.default", name: "Groceries"))
    }

    func testADEV958_emptyState_default_anUnknownListWithNoNameSaysTheShortLine() throws {
        XCTAssertEqual(try empty(.init(surface: .list)), answer("empty.default_no_name"))
    }

    func testADEV958_emptyState_project_withListsAndNoTasksSaysSo() throws {
        XCTAssertEqual(try empty(.init(surface: .project, listCount: 2)), answer("empty.project"))
        XCTAssertEqual(try empty(.init(surface: .project, listCount: 1)), answer("empty.project"))
    }

    func testADEV958_emptyState_project_withNoListsHasNowhereToAdd() throws {
        XCTAssertEqual(try empty(.init(surface: .project, listCount: 0)),
                       answer("empty.no_lists", prompt: false))
    }

    // MARK: - surfaceHeader

    private func header(_ request: SurfaceHeaderRequest) throws -> [HeaderControl] {
        try CoreRules.surfaceHeader(request)
    }

    private let title = HeaderControl(.title)
    private let funnel = HeaderControl(.funnel, opens: "sortAndFilters")
    private let listGear = HeaderControl(.gear, opens: "listSettings")
    private let projectGear = HeaderControl(.gear, opens: "projectSettings")
    private let share = HeaderControl(.share, opens: "share")
    private let viewSwitch = HeaderControl(.viewSwitch, opens: "view")
    private let sidebar = HeaderControl(.sidebarToggle, opens: "sidebar")

    func testADEV958_header_list_theOwnerGetsTitleFunnelGearShare() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true)), [title, funnel, listGear, share])
    }

    func testADEV958_header_list_aMemberHasTheGearButCannotShare() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: false)), [title, funnel, listGear])
    }

    func testADEV958_header_list_withABoardGetsTheViewSwitch() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, hasBoard: true)),
                       [title, viewSwitch, funnel, listGear, share])
    }

    func testADEV958_header_list_boardWithMessagesHiddenOffersThemBack() throws {
        XCTAssertEqual(try header(.init(surface: .list, view: .board, canManage: true, chatPaneHidden: true,
                                        hasBoard: true)),
                       [title, viewSwitch, funnel, listGear, share, HeaderControl(.chatToggle, opens: "chatPane")])
    }

    func testADEV958_header_list_collapsedSidebarLeadsWithItsToggle() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, sidebarCollapsed: true)),
                       [sidebar, title, funnel, listGear, share])
    }

    func testADEV958_header_list_narrowScreenAlwaysHasTheToggle() throws {
        XCTAssertEqual(try header(.init(surface: .list, width: .compact, canManage: true)),
                       [sidebar, title, funnel, listGear, share])
    }

    func testADEV958_header_publicList_aPasserByGetsTheTitleOnly() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: false, public: true)), [title])
    }

    func testADEV958_header_publicList_itsOwnerKeepsEveryControl() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, public: true)),
                       [title, funnel, listGear, share])
    }

    func testADEV958_header_featured_browsingToCopyIsReadOnly() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, featured: true)), [title])
    }

    func testADEV958_header_systemList_theFunnelOpensSortAndFiltersNotSettings() throws {
        XCTAssertEqual(try header(.init(surface: .systemList)), [title, funnel])
    }

    func testADEV958_header_savedView_hasTheFunnelAndNoListToConfigure() throws {
        XCTAssertEqual(try header(.init(surface: .savedView)), [title, funnel])
    }

    func testADEV958_header_project_isTheListsHeaderWithItsOwnSettings() throws {
        let expected = [title, viewSwitch, funnel, projectGear, share]
        XCTAssertEqual(try header(.init(surface: .project, canManage: true)), expected)
        XCTAssertEqual(try header(.init(surface: .project, view: .board, canManage: true)), expected,
                       "project/board-is-the-same-header")
    }

    func testADEV958_header_project_aMemberHasNoShare() throws {
        XCTAssertEqual(try header(.init(surface: .project, canManage: false)),
                       [title, viewSwitch, funnel, projectGear])
    }
}
