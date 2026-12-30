import AstridCore
import XCTest

/// ADEV-958: core's `contracts/fixtures/empty-state.json` and `surface-header.json` (core ADEV-945,
/// the header iOS's since ADEV-997), case by case, through the Swift requests the apps send. A
/// field the Swift side names wrongly, or a default it sends that the core reads differently,
/// answers differently here.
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

    /// Core ADEV-1533: a line that asks for a task is not said to somebody who may not add one.
    func testADEV1535_emptyState_aViewerWhoCannotAddIsNotAskedForATask() throws {
        let asking: [EmptyStateRequest] = [
            .init(surface: .list, public: true, memberCount: 1, canAdd: false),
            .init(surface: .list, memberCount: 3, canAdd: false),
            .init(surface: .list, listName: "Groceries", canAdd: false),
            .init(surface: .project, listCount: 2, canAdd: false),
        ]
        for request in asking {
            XCTAssertEqual(try empty(request), answer("empty.read_only", prompt: false), "\(request)")
        }
        XCTAssertEqual(try empty(.init(surface: .list, system: .myTasks, canAdd: false)),
                       answer("empty.my_tasks", prompt: false), "asks for nothing, so it stays")
        XCTAssertEqual(try empty(.init(surface: .project, listCount: 0, canAdd: false)),
                       answer("empty.no_lists", prompt: false))
    }

    /// Core ADEV-1518: tasks a filter or a search hides are not "no tasks", whatever the surface is.
    /// The filter changes the words and not who may add.
    func testADEV1520_emptyState_hiddenTasksSayNothingMatches() throws {
        XCTAssertEqual(try empty(.init(surface: .list, system: .myTasks, filtered: true)), answer("empty.filtered"))
        XCTAssertEqual(try empty(.init(surface: .list, memberCount: 3, listName: "Groceries", filtered: true)),
                       answer("empty.filtered"))
        XCTAssertEqual(try empty(.init(surface: .project, listCount: 2, filtered: true)), answer("empty.filtered"))
        XCTAssertEqual(try empty(.init(surface: .list, memberCount: 3, canAdd: false, filtered: true)),
                       answer("empty.filtered", prompt: false))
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

    // MARK: - emptyArt

    /// Core's `contracts/fixtures/empty-art.json`, case by case (core ADEV-1356).
    func testADEV1358_emptyArt_givesWayOnANarrowPhone() throws {
        let cases: [(row: Double, art: Double, name: String)] = [
            (272, 96, "phone-320"), (327, 99, "phone-375"), (342, 114, "phone-390"), (354, 126, "phone-402"),
            (382, 154, "phone-430"), (392, 160, "phone-440"), (324, 96, "the last row at the smallest art"),
            (388, 160, "the first row with the whole art"), (300, 96, "a 300 board column"),
            (1000, 160, "tablet"), (0, 96, "no room"),
        ]
        for (row, art, name) in cases {
            XCTAssertEqual(try CoreRules.emptyArt(rowWidth: row), art, name)
        }
    }

    // MARK: - surfaceHeader

    private func header(_ request: SurfaceHeaderRequest) throws -> [HeaderControl] {
        try CoreRules.surfaceHeader(request)
    }

    private let title = HeaderControl(.title)
    private let funnel = HeaderControl(.funnel, opens: "sortAndFilters")
    private let listGear = HeaderControl(.gear, opens: "listSettings")
    private let projectGear = HeaderControl(.gear, opens: "projectSettings")
    private let viewSwitch = HeaderControl(.viewSwitch, opens: "view")
    private let sidebar = HeaderControl(.sidebarToggle, opens: "sidebar")

    func testADEV997_header_list_theOwnerGetsTitleAndOneGearNoShare() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true)), [title, listGear])
    }

    func testADEV997_header_list_aMemberHasTheGear() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: false)), [title, listGear])
    }

    func testADEV997_header_list_withABoardGetsTheRotator() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, hasBoard: true)),
                       [title, viewSwitch, listGear])
    }

    func testADEV997_header_list_messagesNotBesideGetTheRotatorWithoutABoard() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, chatPaneHidden: true)),
                       [title, viewSwitch, listGear])
    }

    func testADEV997_header_list_boardWithMessagesHiddenTurnsToThemWithTheRotator() throws {
        XCTAssertEqual(try header(.init(surface: .list, view: .board, canManage: true, chatPaneHidden: true,
                                        hasBoard: true)),
                       [title, viewSwitch, listGear])
    }

    func testADEV1159_header_list_wideBoardHasTheListsHeaderNoFullScreen() throws {
        XCTAssertEqual(try header(.init(surface: .list, view: .board, canManage: true, hasBoard: true)),
                       [title, viewSwitch, listGear])
    }

    func testADEV997_header_list_narrowBoardHasTheToggleAndTheRotator() throws {
        XCTAssertEqual(try header(.init(surface: .list, view: .board, width: .compact, canManage: true,
                                        chatPaneHidden: true, hasBoard: true)),
                       [sidebar, title, viewSwitch, listGear])
    }

    func testADEV958_header_list_collapsedSidebarLeadsWithItsToggle() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, sidebarCollapsed: true)),
                       [sidebar, title, listGear])
    }

    func testADEV958_header_list_narrowScreenAlwaysHasTheToggle() throws {
        XCTAssertEqual(try header(.init(surface: .list, width: .compact, canManage: true)),
                       [sidebar, title, listGear])
    }

    func testADEV997_header_publicList_aPasserByGetsTheTitleAndTheRotator() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: false, public: true, chatPaneHidden: true)),
                       [title, viewSwitch])
    }

    func testADEV997_header_publicList_aMemberKeepsSettingsAndTheRotator() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: false, member: true, public: true,
                                        chatPaneHidden: true)),
                       [title, viewSwitch, listGear])
    }

    func testADEV997_header_publicList_itsOwnerKeepsEveryControl() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, public: true)), [title, listGear])
    }

    func testADEV997_header_featured_browsingToCopyOffersCopy() throws {
        XCTAssertEqual(try header(.init(surface: .list, canManage: true, featured: true, chatPaneHidden: true)),
                       [title, HeaderControl(.copy, opens: "copyList")])
    }

    func testADEV958_header_systemList_theFunnelOpensSortAndFiltersNotSettings() throws {
        XCTAssertEqual(try header(.init(surface: .systemList)), [title, funnel])
    }

    func testADEV997_header_systemList_messagesNotBesideGetTheRotator() throws {
        XCTAssertEqual(try header(.init(surface: .systemList, chatPaneHidden: true)), [title, viewSwitch, funnel])
    }

    func testADEV958_header_savedView_hasTheFunnelAndNoListToConfigure() throws {
        XCTAssertEqual(try header(.init(surface: .savedView)), [title, funnel])
    }

    func testADEV997_header_project_hasItsSortAndItsOwnSettings() throws {
        XCTAssertEqual(try header(.init(surface: .project, canManage: true)), [title, viewSwitch, funnel, projectGear])
        XCTAssertEqual(try header(.init(surface: .project, canManage: false)), [title, viewSwitch, funnel, projectGear],
                       "project/a-member-has-the-same-header")
    }

    func testADEV1159_header_project_aWideBoardHasTheProjectsHeaderNoFullScreen() throws {
        XCTAssertEqual(try header(.init(surface: .project, view: .board, canManage: true)),
                       [title, viewSwitch, funnel, projectGear])
    }

    func testADEV997_header_project_theGearNeedsProjectMode() throws {
        XCTAssertEqual(try header(.init(surface: .project, canManage: true, projectModeOffered: false)),
                       [title, viewSwitch, funnel])
    }
}
