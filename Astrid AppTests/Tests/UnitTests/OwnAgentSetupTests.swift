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

    /// A list's Members tab offers a plain member their own agents only, and a manager the shared
    /// ones too; nobody is offered somebody else's.
    func testADEV1382TheMembersTabOffersAMemberTheirOwnAgents() {
        func agent(_ id: String, mine: Bool?) -> User {
            var user = User(id: id, email: "\(id)@example.com", name: id, image: nil, isAIAgent: true)
            user.agent = mine.map { UserAgent(kind: "claude", isMine: $0) }
            return user
        }
        let agents = [agent("shared", mine: nil), agent("jons", mine: true), agent("cathys", mine: false)]
        var list = TaskList(id: "l", name: "List")
        list.ownerId = "cathy"
        list.listMembers = [ListMember(id: "m", listId: "l", userId: "jon", role: "member")]
        XCTAssertEqual(ListMembershipActions.offered(agents, on: list, userId: "jon").map(\.id), ["jons"])
        XCTAssertEqual(ListMembershipActions.offered(agents, on: list, userId: "cathy").map(\.id), ["shared", "jons"])
        XCTAssertEqual(ListMembershipActions.offered(agents, on: list, userId: "stranger").map(\.id), [])
    }

    // MARK: The model

    func testADEV1382ChoosingJustMineRegistersItOnceAndKeepsTheSecret() async throws {
        let fake = FakeOwnAgentService()
        fake.made = try agent("a1", kind: "claude")
        let model = CustomAgentsModel(service: fake, addToList: { _, _ in })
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
        let model = CustomAgentsModel(service: fake, addToList: { _, _ in })
        let made = await model.useOwn(kind: "claude")
        XCTAssertNil(made)
        XCTAssertEqual(fake.registeredKinds, [])
        XCTAssertNotNil(model.errorMessage)
    }

    func testADEV1382ARefusedChoiceGoesBack() async throws {
        let fake = FakeOwnAgentService()
        fake.agents = [try agent("a1", kind: "claude", lists: #"[{"id":"l1","name":"Home","workFrom":"onlyMe"}]"#)]
        let model = CustomAgentsModel(service: fake, addToList: { _, _ in })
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
        var added: [String] = []
        let after = try agent("a1", kind: "claude", lists: #"[{"id":"l1","name":"Home","workFrom":"onlyMe"}]"#)
        let model = CustomAgentsModel(service: fake, addToList: { listId, email in
            added.append("\(listId)/\(email)")
            fake.agents = [after]
        })
        await model.load()
        await model.add(before, toList: "l1")
        XCTAssertEqual(added, ["l1/claude-3f9a.oc@example.com"])
        XCTAssertEqual(model.agents[0].lists?.map(\.id), ["l1"])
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

    func updateCustomAgent(id: String, image: String?) async throws -> CustomAgentUpdateResponse {
        CustomAgentUpdateResponse(success: true, image: image)
    }

    func deleteCustomAgent(id: String) async throws {}

    func createCopilotCloudAgentToken() async throws -> MCPUserTokenResponse {
        MCPUserTokenResponse(token: "t", expiresAt: nil)
    }
}
