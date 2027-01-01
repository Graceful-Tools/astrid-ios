//  OwnAgentSetupTests.swift
//  ADEV-1382 — setting up an agent of your own: "I run it" offers one beside the shared agent, its
//  owner says list by list who may give it work, and adds it to a list they can edit.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class OwnAgentSetupTests: XCTestCase {

    private func json(_ command: CoreCommand) throws -> [String: Any] {
        let data = Data(try CoreJSON.encode(command).utf8)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// One of the caller's agents, as `GET /custom-agents/agents` writes it.
    private func agent(_ id: String, kind: String, lists: String = "[]") throws -> CustomAgent {
        try JSONDecoder().decode(CustomAgent.self, from: Data("""
        {"id":"\(id)","email":"\(kind)-3f9a.oc@example.com","name":"Jon's \(kind)","image":null,
         "agentName":"\(kind)-3f9a","status":"idle","registeredAt":"2026-12-28T00:00:00Z",
         "lastActiveAt":null,"oauthClientId":"c1","kind":"\(kind)","ownerId":"jon","chosenName":null,
         "lists":\(lists)}
        """.utf8))
    }

    // MARK: The commands and the wire

    func testADEV1382RegisteringYourOwnSendsItsKindAndNoAddress() throws {
        let sent = try json(CustomAgentCommands.registerOwn(kind: "claude"))
        XCTAssertEqual(sent["kind"] as? String, "registerCustomAgent")
        XCTAssertEqual(sent["agentKind"] as? String, "claude")
        XCTAssertFalse(sent.keys.contains("name"), "the server makes the address")
        XCTAssertFalse(sent.keys.contains("listIds"))
    }

    func testADEV1382WhoCanGiveItWorkIsSentByList() throws {
        let sent = try json(CustomAgentCommands.setWorkFrom(id: "a1", listId: "l1", workFrom: "everyoneOnList"))
        XCTAssertEqual(sent["kind"] as? String, "updateCustomAgent")
        XCTAssertEqual(sent["agentId"] as? String, "a1")
        XCTAssertEqual(sent["workFrom"] as? [String: String], ["l1": "everyoneOnList"])
        XCTAssertFalse(sent.keys.contains("name"), "a name sent would rename it")
    }

    func testADEV1382AnAgentSaysItsKindAndItsLists() throws {
        let mine = try agent("a1", kind: "claude", lists: #"[{"id":"l1","name":"Home","workFrom":"onlyMe"}]"#)
        XCTAssertEqual(mine.kind, "claude")
        XCTAssertEqual(mine.ownerId, "jon")
        XCTAssertEqual(mine.lists, [CustomAgent.Seat(id: "l1", name: "Home", workFrom: "onlyMe")])
        // A server from before kinds sends none of it.
        let old = try JSONDecoder().decode(CustomAgent.self, from: Data("""
        {"id":"a","email":"b.oc@example.com","name":"b","agentName":"b","status":"idle","registeredAt":"x"}
        """.utf8))
        XCTAssertNil(old.lists)
    }

    /// "Jon's Claude" wore the lobster under "Your agents" and Claude's mark in the roster above it.
    func testADEV1382AnAgentWithNoPictureWearsItsToolsMark() throws {
        XCTAssertEqual(try agent("a1", kind: "claude").markAsset, "ai-claude")
        XCTAssertEqual(try agent("a2", kind: "codex").markAsset, "ai-openai")
        XCTAssertEqual(try agent("a3", kind: "custom").markAsset, "ai-openclaw")
    }

    // MARK: Core's answers

    /// The words and their order are core's: only me first, and the choice when nobody chose.
    func testADEV1382WhoCanGiveItWorkIsCoresChoice() throws {
        let unset = try XCTUnwrap(AgentWorkFrom.setting(chosen: nil))
        XCTAssertEqual(unset.choices.map(\.value), ["onlyMe", "everyoneOnList"])
        XCTAssertEqual(unset.selected, "onlyMe")
        XCTAssertEqual(try XCTUnwrap(AgentWorkFrom.setting(chosen: "everyoneOnList")).selected, "everyoneOnList")
        for key in [unset.titleKey] + unset.choices.map(\.titleKey) {
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, "\(key) is not in the app")
        }
    }

    func testADEV1382OnlyAToolCoreKnowsCanBeYourOwn() {
        XCTAssertEqual(AgentKinds.kind(forMailbox: "claude"), "claude")
        XCTAssertEqual(AgentKinds.kind(forMailbox: "codex"), "codex")
        XCTAssertNil(AgentKinds.kind(forMailbox: "somebody-elses-tool"))
    }

    /// Where you can edit, admin or not; never on a GitHub board, whose people are GitHub's.
    func testADEV1382YouCanAddYourOwnAgentWhereYouCanEdit() {
        var list = TaskList(id: "l", name: "List")
        list.ownerId = "cathy"
        XCTAssertFalse(ListPermissions.canAddOwnAgent(to: list, userId: "jon"))
        list.listMembers = [ListMember(id: "m", listId: "l", userId: "jon", role: "member")]
        XCTAssertTrue(ListPermissions.canAddOwnAgent(to: list, userId: "jon"))
        XCTAssertFalse(ListPermissions.canManageMembers(list, userId: "jon"))
        XCTAssertFalse(ListPermissions.canAddOwnAgent(to: list, userId: nil))
        list.isVirtual = true
        XCTAssertFalse(ListPermissions.canAddOwnAgent(to: list, userId: "jon"))
    }

    /// A list's managers add the shared agents; somebody's own is only under its owner's "Your agents".
    func testADEV1382TheSharedAgentsLeaveOutPersonalOnes() {
        func agent(_ id: String, mine: Bool?) -> User {
            var user = User(id: id, email: "\(id)@example.com", name: id, image: nil, isAIAgent: true)
            user.agent = mine.map { UserAgent(kind: "claude", isMine: $0) }
            return user
        }
        let agents = [agent("shared", mine: nil), agent("jons", mine: true), agent("cathys", mine: false)]
        XCTAssertEqual(ListMembershipActions.shared(agents).map(\.id), ["shared"])
    }

    /// Every word the screens say is in the app, with the places its arguments go.
    func testADEV1382TheWordsAreInTheApp() {
        for key in ["setup.add_to_list", "setup.mine", "setup.mine_hint", "setup.shared", "setup.shared_hint",
                    "your_agents"].map({ "agents.personal.\($0)" }) {
            XCTAssertNotEqual(NSLocalizedString(key, comment: ""), key, "\(key) is not in the app")
        }
        let hint = String(format: NSLocalizedString("agents.personal.setup.shared_hint", comment: ""), "Claude", "c@d.cc")
        XCTAssertTrue(hint.contains("Claude") && hint.contains("c@d.cc"), hint)
    }

    // MARK: The model

    /// Web's order: ask only someone who could have one and has none, else straight to the steps.
    func testADEV1382IRunItAsksWhoseOnlyWhenThereIsAChoice() async throws {
        let fake = FakeOwnAgentService()
        fake.made = try agent("a1", kind: "claude")
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in })
        XCTAssertEqual(model.setupStage(kind: "claude", choseShared: false), .loading)
        XCTAssertEqual(model.setupStage(kind: nil, choseShared: false), .steps(ownName: nil))
        await model.load()
        XCTAssertEqual(model.setupStage(kind: "claude", choseShared: false), .ask)
        XCTAssertEqual(model.setupStage(kind: "claude", choseShared: true), .steps(ownName: nil))
        await model.useOwn(kind: "claude")
        XCTAssertEqual(model.setupStage(kind: "claude", choseShared: false), .steps(ownName: "Jon's claude"))
        XCTAssertEqual(model.setupStage(kind: "codex", choseShared: false), .ask)
    }

    func testADEV1382TheStepsStillShowWhenTheAgentsCannotBeRead() async {
        let fake = FakeOwnAgentService()
        fake.failsToList = true
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in })
        await model.load()
        XCTAssertEqual(model.setupStage(kind: "claude", choseShared: false), .steps(ownName: nil))
    }

    func testADEV1382ChoosingJustMineRegistersItOnceAndKeepsTheSecret() async throws {
        let fake = FakeOwnAgentService()
        fake.made = try agent("a1", kind: "claude")
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in })
        await model.load()

        let made = await model.useOwn(kind: "claude")
        XCTAssertEqual(made?.id, "a1")
        XCTAssertEqual(model.registrationResult?.oauth.clientSecret, "secret-once")
        let again = await model.useOwn(kind: "claude")
        XCTAssertEqual(again?.id, "a1")
        XCTAssertEqual(fake.registeredKinds, ["claude"], "one of each kind, not one per visit")
    }

    /// Not knowing which agents there are is not the same as having none.
    func testADEV1382NothingIsMadeWhileTheListOfAgentsIsUnknown() async {
        let fake = FakeOwnAgentService()
        fake.failsToList = true
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in })
        let made = await model.useOwn(kind: "claude")
        XCTAssertNil(made)
        XCTAssertEqual(fake.registeredKinds, [])
        XCTAssertNotNil(model.errorMessage)
    }

    func testADEV1382ARefusedChoiceGoesBack() async throws {
        let fake = FakeOwnAgentService()
        fake.agents = [try agent("a1", kind: "claude", lists: #"[{"id":"l1","name":"Home","workFrom":"onlyMe"}]"#)]
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in })
        await model.load()

        await model.setWorkFrom("everyoneOnList", for: "a1", on: "l1")
        XCTAssertEqual(model.agents[0].lists?[0].workFrom, "everyoneOnList")
        XCTAssertEqual(fake.choices, ["a1/l1/everyoneOnList"])

        fake.refuses = true
        await model.setWorkFrom("onlyMe", for: "a1", on: "l1")
        XCTAssertEqual(model.agents[0].lists?[0].workFrom, "everyoneOnList")
        XCTAssertNotNil(model.errorMessage)
    }

    func testADEV1382AddingItToAListRereadsWhereItIs() async throws {
        let fake = FakeOwnAgentService()
        let before = try agent("a1", kind: "claude")
        fake.agents = [before]
        var changes: [String] = []
        let after = try agent("a1", kind: "claude", lists: #"[{"id":"l1","name":"Home","workFrom":"onlyMe"}]"#)
        let model = CustomAgentsModel(service: fake, changeMembership: { listId, agent, seated in
            changes.append("\(listId)/\(agent.id)/\(seated)")
            fake.agents = [seated ? after : before]
        })
        await model.load()
        let list = TaskList(id: "l1", name: "Home")
        let added = await model.setSeat(before, on: list, seated: true)
        XCTAssertTrue(added)
        XCTAssertEqual(model.agents[0].lists?.first?.workFrom, "onlyMe")
        // Offline, the change is queued and the server cannot be asked: it is shown all the same.
        fake.failsToList = true
        let removed = await model.setSeat(after, on: list, seated: false)
        XCTAssertTrue(removed)
        XCTAssertEqual(model.agents[0].lists, [])
        XCTAssertEqual(changes, ["l1/a1/true", "l1/a1/false"])
    }

    func testADEV1382ARefusedAddLeavesItOffTheList() async throws {
        struct Refused: Error {}
        let fake = FakeOwnAgentService()
        let mine = try agent("a1", kind: "claude")
        fake.agents = [mine]
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in throw Refused() })
        await model.load()
        let added = await model.setSeat(mine, on: TaskList(id: "l1", name: "Home"), seated: true)
        XCTAssertFalse(added)
        XCTAssertEqual(model.agents[0].lists, [])
        XCTAssertNotNil(model.errorMessage)
    }

    /// In a project it joins the project, is opened to the project's lists, and leaves its lists alone.
    func testADEV1685_yourAgentJoinsAProjectAndIsOpenedToIt() async throws {
        let fake = FakeOwnAgentService()
        let mine = try agent("a1", kind: "claude", lists: #"[{"id":"l1","name":"Home","workFrom":"onlyMe"}]"#)
        fake.agents = [mine]
        var changes: [String] = []
        let model = CustomAgentsModel(service: fake, changeMembership: { _, _, _ in XCTFail("no list was asked about") },
                                      changeProject: { projectId, agent, seated in
            changes.append("\(projectId)/\(agent.id)/\(seated)")
            return true
        })
        await model.load()
        fake.failsToList = true
        let launch = SettingsSubject.project(Project(id: "p1", name: "Launch"))
        let added = await model.setSeat(mine, in: launch, seated: true)
        XCTAssertTrue(added)
        XCTAssertEqual(model.agents[0].projects?.map(\.id), ["p1"])
        await model.setWorkFrom("everyoneOnList", for: "a1", on: "p1", scope: .project)
        XCTAssertEqual(model.agents[0].projects?.first?.workFrom, "everyoneOnList")
        XCTAssertEqual(model.agents[0].lists?.first?.workFrom, "onlyMe")
        XCTAssertEqual(fake.choices, ["a1/project p1/everyoneOnList"])
        let removed = await model.setSeat(mine, in: launch, seated: false)
        XCTAssertTrue(removed)
        XCTAssertEqual(model.agents[0].projects, [])
        XCTAssertEqual(changes, ["p1/a1/true", "p1/a1/false"])
        XCTAssertEqual(AgentWorkFrom.setting(chosen: nil, scope: .project)?.choices.map(\.titleKey)
            .contains("agents.personal.work_from.everyone_in_project"), true)
    }

    /// A refusal is said in the reader's language, in core's words.
    func testADEV1382ARefusalIsSaidInCoresWords() {
        let failure = AstridAPIError.httpError(statusCode: 403, message: """
        {"error":"server English","code":"AGENT_NOT_YOURS","reason":{"code":"notYourAgent","key":"agents.personal.not_your_agent"}}
        """)
        XCTAssertEqual(AgentHubErrors.message(failure),
                       NSLocalizedString("agents.personal.not_your_agent", comment: ""))
    }
}

private final class FakeOwnAgentService: CustomAgentsServicing {
    struct Refused: Error {}
    var agents: [CustomAgent] = []
    var made: CustomAgent?
    var failsToList = false
    var refuses = false
    private(set) var registeredKinds: [String] = []
    private(set) var choices: [String] = []

    func getCustomAgents() async throws -> [CustomAgent] {
        if failsToList { throw Refused() }
        return agents
    }

    func registerCustomAgent(name: String, listIds: [String]?) async throws -> CustomAgentRegistrationResult {
        throw Refused()
    }

    func registerOwnAgent(kind: String) async throws -> CustomAgentRegistrationResult {
        registeredKinds.append(kind)
        if let made { agents.append(made) }
        return CustomAgentRegistrationResult(
            agent: CustomAgentRegistrationAgent(id: made?.id ?? "", email: made?.email ?? "", name: made?.name ?? "",
                                                aiAgentType: "openclaw_worker"),
            oauth: CustomAgentRegistrationOAuth(clientId: "c1", clientSecret: "secret-once", scopes: ["read"]),
            config: CustomAgentRegistrationConfig(sseEndpoint: "/sse", apiBase: "/api/v1", tokenEndpoint: "/token"))
    }

    func setCustomAgentWorkFrom(id: String, listId: String, workFrom: String) async throws {
        if refuses { throw Refused() }
        choices.append("\(id)/\(listId)/\(workFrom)")
    }

    func setCustomAgentProjectWorkFrom(id: String, projectId: String, workFrom: String) async throws {
        if refuses { throw Refused() }
        choices.append("\(id)/project \(projectId)/\(workFrom)")
    }

    func updateCustomAgent(id: String, image: String?) async throws -> CustomAgentUpdateResponse {
        CustomAgentUpdateResponse(success: true, image: image)
    }

    func deleteCustomAgent(id: String) async throws {}

    func createCopilotCloudAgentToken() async throws -> MCPUserTokenResponse {
        MCPUserTokenResponse(token: "t", expiresAt: nil)
    }
}
