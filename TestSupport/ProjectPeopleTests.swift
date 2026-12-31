//  ProjectPeopleTests.swift
//  ADEV-1583 (core ADEV-1579, spec astrid-web `docs/specs/PROJECT_MEMBERSHIP.md`): the people a list
//  has through its project, on iPhone, iPad and Mac. The answers come from the pinned core, over a
//  seeded in-memory cache; the names in the tests are the matrix's rows.

import AstridCore
import XCTest
// Compiled into both test targets (AITD-539): one copy, run on both platforms.
#if os(macOS)
@testable import Astrid_Mac
#else
@testable import Astrid_App
#endif

@MainActor
final class ProjectPeopleTests: XCTestCase {

    private func user(_ id: String, _ name: String) -> User {
        User(id: id, email: "\(id)@example.com", name: name, image: nil)
    }

    /// "Alpha" is Boss's, with `me` and Pam in it. "Web" is Lou's, in Alpha, where Pam is an admin
    /// by a seat of her own and Gus has only a seat. "Mobile" is Boss's, in Alpha, with no seats.
    private func session(signedInAs signedIn: String = "me") throws -> CoreSession {
        let people = ["me": user("me", "Me"), "boss": user("boss", "Boss"), "pam": user("pam", "Pam"),
                      "lou": user("lou", "Lou"), "gus": user("gus", "Gus")]
        func seat(_ id: String, _ role: String) -> ListMember {
            ListMember(id: "seat-\(id)", listId: "web", userId: id, role: role, user: people[id])
        }
        var web = TaskList(id: "web", name: "Web", ownerId: "lou")
        web.owner = people["lou"]
        web.projectId = "p1"
        web.listMembers = [seat("pam", "admin"), seat("gus", "member")]
        var mobile = TaskList(id: "mobile", name: "Mobile", ownerId: "boss")
        mobile.owner = people["boss"]
        mobile.projectId = "p1"
        let project = Project(id: "p1", name: "Alpha", ownerId: "boss", owner: people["boss"],
                              members: ["me", "pam"].map {
                                  ProjectMember(id: "pm-\($0)", projectId: "p1", userId: $0, role: "member", user: people[$0])
                              })
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var seed = CoreCommand(kind: "seedCache")
        seed.set("currentUser", people[signedIn])
        seed.set("lists", [web, mobile])
        seed.set("projects", [project])
        struct Seeded: Decodable { let seeded: Bool }
        _ = try session.runBlocking(seed, as: Seeded.self)
        return session
    }

    private func service(_ session: CoreSession) -> ProjectPeopleService {
        ProjectPeopleService(core: { session }, reloadLists: {})
    }

    private func roster(of listId: String, signedInAs who: String = "me") async throws -> ProjectPeople.Roster {
        let service = service(try session(signedInAs: who))
        await service.read(listId: listId, projectId: "p1", refresh: false)
        return try XCTUnwrap(service.rosters[listId])
    }

    // MARK: - The two groups (R1)

    func testADEV1583_eachPersonIsInOneGroup() async throws {
        let roster = try await roster(of: "web")
        XCTAssertEqual(Set(roster.fromProject.map(\.userId)), ["boss", "me", "pam"])
        XCTAssertEqual(Set(roster.onlyOnList.map(\.userId)), ["lou", "gus"])
        XCTAssertEqual(roster.fromProject.count + roster.onlyOnList.count, 5, "nobody twice")
        XCTAssertEqual(roster.fromProject.first { $0.userId == "pam" }?.adminOnList, true,
                       "her seat is said under her name, not in a second row")
        XCTAssertEqual(roster.projectName, "Alpha")
        XCTAssertEqual(ProjectPeople.groupTitle(projectName: roster.projectName), "From Alpha")
    }

    /// Somebody with a seat and no project role cannot see which project it is.
    func testADEV1583_somebodyOnlyOnTheListIsNotToldTheProject() async throws {
        let roster = try await roster(of: "web", signedInAs: "gus")
        XCTAssertFalse(roster.canAddToProject)
        XCTAssertNotEqual(roster.leave, .project)
        XCTAssertFalse(ProjectPeople.groupTitle(projectName: nil).contains("%"))
    }

    /// The whole project is offered to those who may add to it, and nobody else (B1, B4).
    func testADEV1583_onlyThoseAllowedAreOfferedTheWholeProject() async throws {
        let owner = try await roster(of: "web", signedInAs: "boss")
        XCTAssertTrue(owner.canAddToProject)
        let member = try await roster(of: "web")
        XCTAssertFalse(member.canAddToProject)
        XCTAssertFalse(member.fromProject.contains(where: \.canRemoveFromProject))
        let listOwner = try await roster(of: "web", signedInAs: "lou")
        XCTAssertTrue(listOwner.canAddToList)
        XCTAssertFalse(listOwner.canAddToProject)
    }

    /// The project's owner is fixed; its members can be changed and removed by the owner (B1, B3).
    func testADEV1583_theProjectsOwnerIsNeverOfferedForRemoval() async throws {
        let roster = try await roster(of: "web", signedInAs: "boss")
        let boss = try XCTUnwrap(roster.fromProject.first { $0.userId == "boss" })
        XCTAssertFalse(boss.canRemoveFromProject)
        XCTAssertTrue(boss.projectRoleChoices.isEmpty)
        let pam = try XCTUnwrap(roster.fromProject.first { $0.userId == "pam" })
        XCTAssertTrue(pam.canRemoveFromProject)
        XCTAssertTrue(pam.hasActions)
    }

    // MARK: - Leaving (L8)

    func testADEV1583_somebodyThereThroughTheProjectLeavesTheProject() async throws {
        let roster = try await roster(of: "web")
        XCTAssertEqual(roster.leave, .project)
        var web = TaskList(id: "web", name: "Web", ownerId: "lou")
        web.projectId = "p1"
        XCTAssertEqual(ListMembershipRoster.leaveOption(for: web, userId: "me", roster: roster), .leaveProject)
        XCTAssertEqual(ListMembershipRoster.leaveOption(for: web, userId: "me", roster: nil), .none,
                       "with the feature off the tab stays as it was")
        web.ownerId = "me"
        XCTAssertEqual(ListMembershipRoster.leaveOption(for: web, userId: "me", roster: roster), .transferOwnership,
                       "a list's owner still hands it over first")
    }

    // MARK: - What a change does to people (L2, L10, M2, M8)

    func testADEV1583_removingSomebodyNamesTheListsTheyStayOn() async throws {
        let read = await service(try session(signedInAs: "boss")).previewDeparture(projectId: "p1", userId: "pam")
        let departure = try XCTUnwrap(read)
        XCTAssertEqual(departure.loses.map(\.name), ["Mobile"])
        XCTAssertEqual(departure.stillOnLists.map(\.name), ["Web"])
        let detail = ProjectPeople.removalDetail(departure)
        XCTAssertTrue(detail.contains("Mobile"))
        XCTAssertTrue(detail.contains("Web"))
        XCTAssertFalse(detail.contains("%"))
    }

    func testADEV1583_movingAListOutNamesWhoLosesIt() async throws {
        let read = await service(try session(signedInAs: "lou")).previewMove(listId: "web", to: nil)
        let change = try XCTUnwrap(read)
        XCTAssertEqual(Set(change.loses.map(\.userId)), ["boss", "me"], "Pam and Gus have seats of their own")
        XCTAssertTrue(change.gains.isEmpty)
        let detail = ProjectPeople.moveDetail(change)
        XCTAssertTrue(detail.contains("Boss"))
        XCTAssertFalse(detail.contains("Pam"))
        XCTAssertFalse(detail.contains("\n"), "nobody gains it, so there is no line for that")
    }

    /// Read while the dialog is drawn, so on the blocking path, which refuses anything that could
    /// reach the network.
    func testADEV1583_deletingAProjectSaysHowManyLoseItsLists() throws {
        let core = try session(signedInAs: "boss")
        let detail = ProjectPeople.deletionDetail("Base.", projectId: "p1", core: core)
        XCTAssertTrue(detail.hasPrefix("Base.\n\n"))
        XCTAssertFalse(detail.contains("%"))
        XCTAssertEqual(ProjectPeople.deletionDetail("Base.", projectId: nil, core: core), "Base.")
    }

    // MARK: - Asking before a list moves

    private func affected(_ name: String) -> ProjectPeople.Affected {
        .init(userId: name, initials: String(name.prefix(1)), user: user(name.lowercased(), name))
    }

    private func prompt(_ change: ProjectPeople.AccessChange?, moved: @escaping (String?) -> Void) -> ListMovePrompt {
        ListMovePrompt(preview: { _, _ in change }, move: { _, to in moved(to) })
    }

    func testADEV1583_aMoveThatChangesNobodysAccessDoesNotAsk() async {
        for change in [nil, ProjectPeople.AccessChange(gains: [], loses: [], namesShown: 3)] {
            var moves: [String?] = []
            let prompt = prompt(change) { moves.append($0) }
            await prompt.request(listId: "web", listName: "Web", to: "p2", projectName: "Beta")
            XCTAssertEqual(moves, ["p2"])
            XCTAssertTrue(prompt.asks.isEmpty)
        }
    }

    func testADEV1583_aMoveThatDoesAsksFirst() async throws {
        var moves: [String?] = []
        let prompt = prompt(.init(gains: [affected("Ann")], loses: [], namesShown: 3)) { moves.append($0) }
        await prompt.request(listId: "web", listName: "Web", to: "p2", projectName: "Beta")
        await prompt.request(listId: "web", listName: "Web", to: nil, projectName: "Alpha")
        XCTAssertTrue(moves.isEmpty, "nothing moves before the answer")
        let first = try XCTUnwrap(prompt.asks.first)
        XCTAssertTrue(first.detail.contains("Ann"))
        prompt.answer(first, moves: false)
        XCTAssertTrue(moves.isEmpty)
        prompt.answer(try XCTUnwrap(prompt.asks.first), moves: true)
        XCTAssertEqual(moves, [nil])
        XCTAssertTrue(prompt.asks.isEmpty)
        prompt.answer(first, moves: true)
        XCTAssertEqual(moves.count, 1, "an answered question moves nothing twice")
    }

    // MARK: - Words

    func testADEV1583_namesAreCutWhereTheCoreSays() {
        let people = ["Ann", "Bob", "Cy", "Dee"].map(affected)
        XCTAssertEqual(ProjectPeople.names(people, shown: 9), "Ann, Bob, Cy, Dee")
        let cut = ProjectPeople.names(people, shown: 2)
        XCTAssertTrue(cut.hasPrefix("Ann, Bob"))
        XCTAssertTrue(cut.contains("2"))
        XCTAssertFalse(cut.contains("Cy"))
        XCTAssertEqual(ProjectPeople.name(of: nil, initials: "ZZ"), "ZZ")
    }

    /// A refusal is said in the shared words, and one with none says what the server said (B3, R5).
    func testADEV1583_refusalsAreNamed() {
        for code in ["PROJECT_MEMBERS_FORBIDDEN", "PROJECT_OWNER_FIXED", "AGENTS_JOIN_LISTS",
                     "PROJECT_MEMBERS_ON_GITHUB", "PROJECT_IS_GOALS_ONLY", "MEMBER_VIA_PROJECT"] {
            guard let key = ProjectPeople.refusalKey(for: code) else { return XCTFail(code) }
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, key)
        }
        XCTAssertNil(ProjectPeople.refusalKey(for: "SOMETHING_ELSE"))
        XCTAssertNil(ProjectPeople.refusalKey(for: nil))
    }

    /// A change that did not reach the server is said on the tab, and the groups stay as they were.
    func testADEV1583_offlineNothingLooksDone() async throws {
        let session = try CoreSession(cachePath: ":memory:", baseURL: "http://127.0.0.1:9",
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        let service = service(session)
        let done = await service.add(email: "new@example.com", role: "member", to: "p1", from: "web")
        XCTAssertFalse(done)
        XCTAssertEqual(service.errors["web"]?.isEmpty, false)
        XCTAssertNil(service.changing)
    }

    // MARK: - While the flag is off

    func testADEV1583_offeredOnlyWithProjectsAndTheFlag() {
        XCTAssertTrue(ProjectPeople.isOffered(projects: true, flagEnabled: true))
        XCTAssertFalse(ProjectPeople.isOffered(projects: false, flagEnabled: true))
        XCTAssertFalse(ProjectPeople.isOffered(projects: true, flagEnabled: false))
        XCTAssertEqual(AstridFeature.projectMembers.rawValue, "project_members")
    }

    func testADEV1583_theStandInNeedsAUITestLaunch() {
        XCTAssertTrue(UITestProjectPeople.isOn(arguments: ["-uiTesting", "-uiTestProjectPeople"]))
        XCTAssertFalse(UITestProjectPeople.isOn(arguments: ["-uiTestProjectPeople"]))
        XCTAssertFalse(UITestProjectPeople.isOn(arguments: ["-uiTesting"]))
    }

    /// With the flag on, somebody on the list through its project opens its settings and Messages.
    func testADEV1583_aProjectRoleOpensSettingsAndMessages() {
        let held = ProjectService.shared.projects
        defer { ProjectService.shared.projects = held }
        ProjectService.shared.projects = [
            Project(id: "p1", name: "Alpha", ownerId: "boss",
                    members: [ProjectMember(id: "pm", userId: "me", role: "member")]),
        ]
        var web = TaskList(id: "web", name: "Web", ownerId: "lou")
        web.projectId = "p1"
        XCTAssertTrue(ListPermissions.canOpenSettings(web, userId: "me", countsProject: true))
        XCTAssertTrue(ListPermissions.hasMessages(web, userId: "me", countsProject: true))
        XCTAssertFalse(ListPermissions.canOpenSettings(web, userId: "me", countsProject: false))
        XCTAssertFalse(ListPermissions.canOpenSettings(web, userId: "stranger", countsProject: true))
        XCTAssertFalse(ListPermissions.hasMessages(web, userId: "stranger", countsProject: true))
    }
}
