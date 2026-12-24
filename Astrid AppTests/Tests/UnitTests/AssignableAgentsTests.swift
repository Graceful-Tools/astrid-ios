//  AssignableAgentsTests.swift
//  ADEV-1123 — for one fresh account, quick add offered no agents on an iPhone and six on an iPad.
//
//  The sheet only read `AIAgentCache`, and chat, which an iPad shows beside the list, wrote its own
//  list of agents into it. Every picker now asks `AssignableAgents`, whose cache chat cannot write.

import XCTest
@testable import Astrid_App

@MainActor
final class AssignableAgentsTests: DefaultsTestCase {

    private struct Offline: Error {}

    private func agent(_ id: String, connected: Bool? = nil) -> User {
        var user = User(id: id, email: "\(id)@example.com", name: id.capitalized, image: nil)
        user.isAIAgent = true
        user.isConnected = connected
        return user
    }

    private let me = User(id: "me", email: "me@example.com", name: "Me", image: nil)

    /// What the user search answers for a fresh account: people too, which are not agents.
    private var answer: [User] {
        [agent("neo", connected: true), agent("claude", connected: false), agent("gemini", connected: false), me]
    }

    /// Chat's list says nothing about connections.
    private var chatsList: [User] { ["astrid", "claude", "gemini", "openai"].map { agent($0) } }

    private var chatCache: AIAgentCache { AIAgentCache(defaults: defaults) }
    private var pickerCache: AIAgentCache { AIAgentCache(defaults: defaults, key: AIAgentCache.assignableKey) }

    private func store(_ search: @escaping () async throws -> [User]) -> AssignableAgents {
        AssignableAgents(cache: pickerCache, search: search)
    }

    /// What the core offers a picker holding `agents`, on a list that has Claude and Neo as members:
    /// each id, and whether it can be picked. Gemini is not a member (ADEV-1190).
    private func offered(_ agents: [User]) throws -> [String] {
        var list = TaskList(id: "l", name: "List")
        list.listMembers = ["claude", "neo"].map {
            ListMember(id: "lm-\($0)", listId: "l", userId: $0, role: "MEMBER", user: nil)
        }
        let session = try CoreBoardFixture.session(lists: [list], projects: [])
        let question = AssigneeQuestion(listIds: ["l"], agents: agents, currentUser: me)
        let answer = try CoreRowsFixture.wait(session, question.command, as: AssigneeAnswer.self)
        return AssigneeRow.rows(answer, currentUserId: "me").map { "\($0.id)\($0.isAssignable ? "" : " (off)")" }
    }

    // MARK: - The bug

    /// An iPhone, which has never shown chat, and an iPad, which has: the same agents.
    func testADEV1123AnEmptyCacheAndOneChatFilledOfferTheSameAgents() async throws {
        let iPhone = store { self.answer }
        XCTAssertEqual(iPhone.agents, [])
        await iPhone.refresh()
        let onIPhone = try offered(iPhone.agents)

        pickerCache.clear()
        chatCache.save(chatsList)
        let iPad = store { self.answer }
        XCTAssertEqual(iPad.agents, [], "chat's list is not the pickers' answer")
        await iPad.refresh()

        XCTAssertEqual(try offered(iPad.agents), onIPhone)
        XCTAssertEqual(onIPhone, ["__unassigned__", "claude (off)", "neo", "me"])
    }

    /// Chat loading after a picker has asked leaves the pickers' offline copy alone.
    func testADEV1123ChatDoesNotOverwriteThePickersCache() async {
        await store { self.answer }.refresh()
        chatCache.save(chatsList)
        let offline = store { throw Offline() }
        await offline.refresh()
        XCTAssertEqual(offline.agents.map(\.id), ["neo", "claude", "gemini"])
        XCTAssertEqual(offline.agents.map(\.isConnected), [true, false, false])
    }

    // MARK: - The answer moves on

    /// Connecting an agent changes no id, and must still reach the picker and its question.
    func testADEV1123ConnectingAnAgentAloneRefreshesThePickers() async {
        var connected = false
        let agents = store { [self.agent("claude", connected: connected)] }
        await agents.refresh()
        let before = AssigneeQuestion(listIds: [], agents: agents.agents)
        connected = true
        await agents.refresh()
        let after = AssigneeQuestion(listIds: [], agents: agents.agents)
        XCTAssertEqual(agents.agents.map(\.isConnected), [true])
        XCTAssertNotEqual(before, after)
        XCTAssertNotEqual(before.key, after.key, "the answers are kept by key")
    }

    /// The server saying there are none is an answer, unlike a failure.
    func testADEV1123NoAgentsIsAnAnswer() async {
        await store { self.answer }.refresh()
        let agents = store { [self.me] }
        await agents.refresh()
        XCTAssertEqual(agents.agents, [])
        XCTAssertNil(pickerCache.load())
    }

    /// An answer that lands after sign-out belongs to the account that left.
    func testADEV1123AnAnswerAfterSignOutIsDropped() async {
        var release: CheckedContinuation<Void, Never>?
        let asked = expectation(description: "asked")
        let agents = store {
            await withCheckedContinuation { release = $0; asked.fulfill() }
            return self.answer
        }
        let refresh = _Concurrency.Task { await agents.refresh() }
        await fulfillment(of: [asked], timeout: 5)
        agents.reset()
        release?.resume()
        await refresh.value
        XCTAssertEqual(agents.agents, [])
        XCTAssertNil(pickerCache.load())
    }

    // MARK: - Everything else that reads an agent

    /// A mention or an avatar knows an agent from either list, chat's record first.
    func testADEV1123KnownAgentsAreBothLists() {
        let known = AIAgentCache.merged(chatsList, answer.filter { $0.isAIAgent == true })
        XCTAssertEqual(known.map(\.id), ["astrid", "claude", "gemini", "openai", "neo"])
        XCTAssertNil(known[1].isConnected)
        XCTAssertEqual(AIAgentCache.merged([], chatsList), chatsList)
    }

    /// The field crosses the wire, and a record without it stays without it.
    func testADEV1123AUserCarriesIsConnected() throws {
        let json = #"[{"id":"claude","isAIAgent":true,"isConnected":false},{"id":"me"}]"#
        let users = try JSONDecoder().decode([User].self, from: Data(json.utf8))
        XCTAssertEqual(users.map(\.isConnected), [false, nil])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(users[1]), as: UTF8.self).contains("isConnected"))
    }
}
