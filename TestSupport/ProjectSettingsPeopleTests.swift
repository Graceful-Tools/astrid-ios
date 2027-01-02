//  ProjectSettingsPeopleTests.swift
//  ADEV-1679: Project settings' Members tab on iPhone, iPad and Mac. It draws the roster a list's
//  Members tab draws, read from the pinned core with no list.

import AstridCore
import XCTest
// Compiled into both test targets (AITD-539): one copy, run on both platforms.
#if os(macOS)
@testable import Astrid_Mac
#else
@testable import Astrid_App
#endif

@MainActor
final class ProjectSettingsPeopleTests: XCTestCase {

    private func user(_ id: String) -> User { User(id: id, email: "\(id)@example.com", name: id.capitalized, image: nil) }

    /// "Alpha" is Boss's, with Ada an admin of it and Pam a member.
    private func alpha(adding extra: [String] = []) -> Project {
        let seats = [("ada", "admin"), ("pam", "member")] + extra.map { ($0, "member") }
        return Project(id: "p1", name: "Alpha", ownerId: "boss", owner: user("boss"), members: seats.map {
            ProjectMember(id: "pm-\($0.0)", projectId: "p1", userId: $0.0, role: $0.1, user: user($0.0))
        })
    }

    private func seed(_ session: CoreSession, as signedIn: String, projects: [Project]) throws {
        var command = CoreCommand(kind: "seedCache")
        command.set("currentUser", user(signedIn))
        command.set("lists", [TaskList]())
        command.set("projects", projects)
        struct Seeded: Decodable { let seeded: Bool }
        let answer = try session.runBlocking(command, as: Seeded.self)
        XCTAssertTrue(answer.seeded)
    }

    private func session(as signedIn: String, server: String = CoreSearchFixture.server) throws -> CoreSession {
        let session = try CoreSession(cachePath: ":memory:", baseURL: server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        try seed(session, as: signedIn, projects: [alpha()])
        return session
    }

    private func roster(as signedIn: String) async throws -> ProjectPeople.Roster {
        let session = try session(as: signedIn)
        let service = ProjectPeopleService(core: { session }, reloadLists: {})
        await service.read(listId: nil, projectId: "p1", refresh: false)
        XCTAssertTrue(service.rosters.isEmpty, "no list was asked about")
        return try XCTUnwrap(service.roster(for: alpha()))
    }

    // MARK: - The tabs

    /// Core's tabs (ADEV-1685), the ones a list has where both have them.
    func testADEV1685_theTabsAreCores() throws {
        typealias TabId = ListSettingsLayout.TabId
        let tabs = ProjectSettings.tabs(showsPeople: true, canEdit: true)
        XCTAssertEqual(tabs.map(\.id), [TabId.membership, TabId.admin, TabId.projectAgents])
        XCTAssertEqual(ProjectSettings.tabs(showsPeople: true, canEdit: false).map(\.id), [TabId.membership],
                       "a member has nothing to edit")
        let agents = try XCTUnwrap(tabs.last)
        for section in ["project", "boardColumns", "boardRows", "goals", "connectedServices", "ideas", "aiAgent", "agentPolicy"] {
            XCTAssertTrue(agents.has(section), section)
        }
    }

    func testADEV1685_adminIsTheDefaultListThenCoresSections() throws {
        let admin = try XCTUnwrap(ProjectSettings.tabs(showsPeople: true, canEdit: true)
            .first { $0.id == ListSettingsLayout.TabId.admin })
        XCTAssertEqual(ProjectSettings.sections(tab: admin, offersDelete: true),
                       [.defaultList, .details, .projectLists, .delete])
        XCTAssertEqual(ProjectSettings.sections(tab: admin, offersDelete: false), [.defaultList, .details, .projectLists])
    }

    /// Both agent sections are offered to a list and a project by one rule.
    func testADEV1685_theAgentPartsAreOfferedToBoth() {
        for subject in [ListSettingsLayout.SettingsFor.list, .project] {
            let editor = ListSettingsLayout.parts(settingsFor: subject, canEditSettings: true, canEditTasks: true).map(\.id)
            XCTAssertTrue(editor.contains(ListSettingsLayout.PartId.sharedAgents), subject.rawValue)
            XCTAssertTrue(editor.contains(ListSettingsLayout.PartId.ownAgents), subject.rawValue)
            let member = ListSettingsLayout.parts(settingsFor: subject, canEditSettings: false, canEditTasks: true).map(\.id)
            XCTAssertFalse(member.contains(ListSettingsLayout.PartId.sharedAgents), subject.rawValue)
            XCTAssertTrue(member.contains(ListSettingsLayout.PartId.ownAgents), subject.rawValue)
        }
    }

    func testADEV1685_aProjectsSettingReadsAcrossItsLists() {
        XCTAssertEqual(SharedListSetting(["a", "a"]).value, "a")
        XCTAssertFalse(SharedListSetting([nil, nil]).differs)
        XCTAssertTrue(SharedListSetting(["a", nil]).differs)
        XCTAssertNil(SharedListSetting(["a", "b"]).value)
        XCTAssertFalse(SharedListSetting([]).differs)

        var inProject = TaskList(id: "l1", name: "Design")
        inProject.projectId = "p1"
        var status = TaskList(id: "l2", name: "Ready")
        status.projectId = "p1"
        status.listType = "status"
        XCTAssertEqual(SettingsSubject.lists(of: "p1", in: [inProject, status, TaskList(id: "l3", name: "Home")]).map(\.id), ["l1"])
    }

    /// An agent in the project is on its lists, and is taken out there, not on the list.
    func testADEV1685_anAgentInTheProjectIsHereThroughIt() async throws {
        let agent = "pam@example.com"
        let roster = try await roster(as: "boss")
        XCTAssertEqual(SharedAgentSeat.on(roster: roster, email: agent, isMember: true), .throughProject)
        XCTAssertEqual(SharedAgentSeat.on(roster: roster, email: "zed@example.com", isMember: true), .here)
        XCTAssertEqual(SharedAgentSeat.on(roster: nil, email: agent, isMember: false), .absent)
    }

    /// With `project_members` off, project settings is what it was, and the Mac has no gear for it.
    func testADEV1679_withTheFlagOffNothingShows() {
        XCTAssertEqual(ProjectSettings.tabs(showsPeople: false, canEdit: true).map(\.id), [ListSettingsLayout.TabId.admin])
        XCTAssertFalse(ProjectSettings.showsMacGear(project: alpha(), offered: true, showsPeople: false))
        XCTAssertTrue(ProjectSettings.showsMacGear(project: alpha(), offered: true, showsPeople: true))
        XCTAssertFalse(ProjectSettings.showsMacGear(project: alpha(), offered: false, showsPeople: true))
        XCTAssertFalse(ProjectSettings.showsMacGear(project: nil, offered: true, showsPeople: true))
    }

    // MARK: - Who is offered what

    func testADEV1679_theOwnerChangesEverybodyButThemselves() async throws {
        let roster = try await roster(as: "boss")
        XCTAssertEqual(Set(roster.fromProject.map(\.userId)), ["boss", "ada", "pam"])
        XCTAssertTrue(roster.onlyOnList.isEmpty, "there is no list, so nobody is only on it")
        XCTAssertTrue(roster.canAddToProject)
        XCTAssertNotEqual(roster.leave, .project, "the owner cannot leave")
        let pam = try XCTUnwrap(roster.fromProject.first { $0.userId == "pam" })
        XCTAssertTrue(pam.canRemoveFromProject)
        XCTAssertTrue(pam.projectRoleChoices.contains("admin"))
        XCTAssertTrue(pam.listRoleChoices.isEmpty, "nothing about a list is offered")
        XCTAssertFalse(pam.adminOnList)
        XCTAssertEqual(roster.fromProject.first { $0.userId == "boss" }?.hasActions, false)
    }

    /// An admin's own row offers no removal: they leave instead.
    func testADEV1679_anAdminLeavesRatherThanRemovingThemselves() async throws {
        let roster = try await roster(as: "ada")
        XCTAssertTrue(roster.canAddToProject)
        XCTAssertEqual(roster.fromProject.first { $0.userId == "ada" }?.canRemoveFromProject, false)
        XCTAssertEqual(roster.fromProject.first { $0.userId == "pam" }?.canRemoveFromProject, true)
        XCTAssertEqual(roster.leave, .project)
    }

    func testADEV1679_aMemberSeesEverybodyAndMayOnlyLeave() async throws {
        let roster = try await roster(as: "pam")
        XCTAssertEqual(roster.fromProject.count, 3)
        XCTAssertFalse(roster.canAddToProject)
        XCTAssertFalse(roster.fromProject.contains(where: \.hasActions))
        XCTAssertEqual(roster.leave, .project)
    }

    // MARK: - Changes

    func testADEV1679_aRefusedChangeIsSaidOnTheProjectsTab() async throws {
        let session = try session(as: "boss", server: "http://127.0.0.1:9")
        let service = ProjectPeopleService(core: { session }, reloadLists: {})
        let done = await service.add(email: "new@example.com", role: "member", to: "p1", from: nil)
        XCTAssertFalse(done)
        XCTAssertEqual(service.errors["p1"]?.isEmpty, false)
        XCTAssertNil(service.changing)
    }

    /// No list is open, so nothing but the project itself says it is on screen.
    func testADEV1679_aChangeOnAnotherDeviceIsDrawn() async throws {
        let session = try session(as: "boss")
        let service = ProjectPeopleService(core: { session }, reloadLists: {})
        await service.read(listId: nil, projectId: "p1", refresh: false)
        try seed(session, as: "boss", projects: [alpha(adding: ["zoe"])])
        service.coreDidChange(.synced(taskIds: [], listIds: []))
        var joined = false
        for _ in 0..<100 where !joined {
            try await _Concurrency.Task.sleep(nanoseconds: 50_000_000)
            joined = service.roster(for: alpha())?.fromProject.contains { $0.userId == "zoe" } == true
        }
        XCTAssertTrue(joined, "Zoe joined on another device")
    }
}
