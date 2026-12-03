import XCTest
@testable import Astrid_App

/// ADEV-529: List Settings draws astrid-core's `listSettings` layout (core ADEV-528) rather than
/// hand-ordering its tabs. These are cases of core's fixture `contracts/fixtures/list-settings.json`,
/// asked through the pinned binary, plus the mapping from a `TaskList` to the question.
final class ListSettingsLayoutTests: XCTestCase {

    private func list(projectId: String? = nil, listType: String? = nil, isVirtual: Bool = false) -> TaskList {
        var list = TestHelpers.createTestList(isVirtual: isVirtual)
        list.projectId = projectId
        list.listType = listType
        return list
    }

    private func tabIds(_ list: TaskList, canEdit: Bool) -> [String] {
        ListSettingsLayout.tabs(for: list, canEditSettings: canEdit).map(\.id)
    }

    func testEditorsGetIOSOrderWithProjectAndAgentsLast_ADEV529() {
        XCTAssertEqual(tabIds(list(projectId: "p1"), canEdit: true),
                       ["filters", "members", "insights", "admin", "projectAgents"])
    }

    func testAReaderSeesFiltersMembersAndInsightsOnly_ADEV529() {
        XCTAssertEqual(tabIds(list(projectId: "p1"), canEdit: false), ["filters", "members", "insights"])
    }

    func testASavedFilterHasNoInsightsAndNoProjectTab_ADEV529() {
        XCTAssertEqual(tabIds(list(isVirtual: true), canEdit: true), ["filters", "members", "admin"])
    }

    func testAdminNoLongerHoldsTheProjectOrAgentSections_ADEV529() throws {
        let admin = try XCTUnwrap(ListSettingsLayout.tabs(for: list(projectId: "p1"), canEditSettings: true)
            .first { $0.id == "admin" })
        XCTAssertEqual(admin.sectionIds, ["nameAndDescription", "appearance", "defaultTaskSettings",
                                          "externalSync", "recentlyCompleted", "listId", "dangerZone"])
    }

    func testProjectAgentsInAProjectWithABoard_ADEV529() throws {
        let tab = try XCTUnwrap(ListSettingsLayout.tabs(for: list(projectId: "p1"), canEditSettings: true)
            .first { $0.id == "projectAgents" })
        XCTAssertEqual(tab.titleKey, "list_settings.tab.project_agents")
        XCTAssertEqual(tab.sectionIds, ["project", "boardColumns", "boardRows", "goals",
                                        "connectedServices", "ideas", "aiAgent", "agentPolicy"])
    }

    func testOutsideAProjectOnlyProjectGoalsAgentAndPolicy_ADEV529() throws {
        let tab = try XCTUnwrap(ListSettingsLayout.tabs(for: list(), canEditSettings: true)
            .first { $0.id == "projectAgents" })
        XCTAssertEqual(tab.sectionIds, ["project", "goals", "aiAgent", "agentPolicy"])
    }

    func testTheQuestionForAStatusList_ADEV529() {
        let request = ListSettingsLayout.request(for: list(projectId: "p1", listType: "status"), canEditSettings: true)
        XCTAssertEqual(request.listKind, "status")
        XCTAssertTrue(request.inProject)
        XCTAssertTrue(request.hasBoard)
        XCTAssertTrue(request.filtersAsTab)
    }

    func testEveryTabTitleIsLocalized_ADEV529() {
        for tab in ListSettingsLayout.tabs(for: list(projectId: "p1"), canEditSettings: true) {
            let key = tab.titleKey ?? ""
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, "missing string for \(key)")
        }
    }
}
