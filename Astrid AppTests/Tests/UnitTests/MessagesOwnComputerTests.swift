//  MessagesOwnComputerTests.swift
//  ADEV-1286 — "I run it" for Messages: the person's own computer answers, this device must not, and
//  the conversation says what is happening from the moment a message is sent.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class MessagesOwnComputerTests: DefaultsTestCase {

    private let server = OnDeviceAstrid.Device(onDeviceChosen: false, onDeviceAvailable: true)
    private let personal = "virtual-chat:me:my-tasks"

    /// What the server says about the computer, and how often it was asked.
    private final class Computer {
        var status: ChatComputerStatus.Open?
        var enabled = true
        var reads = 0
        func answer() -> ChatComputerStatus {
            reads += 1
            return ChatComputerStatus(enabled: enabled,
                                      computer: .init(online: true, lastSeenAt: nil, name: nil), status: status)
        }
    }

    private func chat(_ computer: Computer = Computer(), online: Bool = true,
                      quietAfter: Duration = .seconds(45)) throws -> ChatService {
        let session = try CoreSession(cachePath: ":memory:", baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var seed = CoreCommand(kind: "seedCache")
        seed.set("channels", [ChatChannel(id: "c1", listId: "l1"), ChatChannel(id: "c7", virtualKey: personal)])
        _ = try session.runBlocking(seed, as: JSONValue.self)
        let defaults = self.defaults!
        let chat = ChatService(core: { session }, defaults: defaults, computer: { _ in computer.answer() },
                               isOnline: { online }, quietAfter: quietAfter)
        chat.channelForList = ["l1": "c1", personal: "c7"]
        return chat
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await _Concurrency.Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: - Exactly one answer

    func testThisDeviceDoesNotAnswerWhenThePersonsComputerDoes_ADEV1286() throws {
        let chat = try chat()
        chat.remember(AIAssistantSettings(defaultAgentId: kAppleFoundationModelId, preferredService: nil))
        func responder() -> OnDeviceAstrid.Reply.Responder {
            OnDeviceAstrid.reply(to: "hi", listId: nil,
                                 device: .now(chat: chat, onDeviceAvailable: true)).responder
        }
        XCTAssertEqual(responder(), .onDevice, "nobody who has not changed the choice loses Apple Intelligence")
        chat.rememberMessagesMode(.polling)
        XCTAssertEqual(responder(), .server, "the server calls no provider then; it hands it to the computer")
        chat.rememberMessagesMode(.api)
        XCTAssertEqual(responder(), .onDevice)
    }

    func testTheChoiceIsKeptAcrossLaunchesAndForgottenAtSignOut_ADEV1286() throws {
        let first = try chat()
        XCTAssertFalse(first.isOwnComputerChosen)
        first.rememberMessagesMode(.polling)
        XCTAssertTrue(try chat().isOwnComputerChosen)
        first.rememberMessagesMode(nil)
        XCTAssertFalse(first.isOwnComputerChosen, "a server that stopped offering the choice")
        first.rememberMessagesMode(.polling)
        first.forgetAIAssistantSettings()
        XCTAssertFalse(try chat().isOwnComputerChosen)
    }

    // MARK: - From the moment it is sent

    func testWorkingShowsAsSoonAsAMessageToAstridIsSent_ADEV1286() async throws {
        let chat = try chat()
        _ = try await chat.sendMessage(channelId: "c7", content: "plan the week", askAstrid: server)
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .working(agent: Brand.appName))

        _ = try await chat.sendMessage(channelId: "c1", content: "morning all", askAstrid: server)
        XCTAssertNil(chat.statusLine(channelId: "c1"), "a message to people is not hers to answer")
        _ = try await chat.sendMessage(channelId: "c1", content: "@[Astrid](a1) what is due?", askAstrid: server)
        XCTAssertEqual(chat.statusLine(channelId: "c1"), .working(agent: Brand.appName))
    }

    func testNothingShowsWhileOffline_ADEV1286() async throws {
        let chat = try chat(online: false)
        _ = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: server)
        XCTAssertNil(chat.statusLine(channelId: "c7"))
    }

    func testWorkingGoesWhenNobodyRenewsIt_ADEV1286() async throws {
        let chat = try chat(quietAfter: .milliseconds(50))
        chat.coreDidChange(.agentTyping(channelId: "c7", taskId: nil, agentName: "Claude", active: true))
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .working(agent: "Claude"))
        await settle { chat.statusLine(channelId: "c7") == nil }
        XCTAssertNil(chat.statusLine(channelId: "c7"))
    }

    func testAnErrorAndATakenBackMessageEndIt_ADEV1286() async throws {
        let chat = try chat()
        let sent = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: server)
        try await chat.deleteMessage(id: sent.id, channelId: "c7")
        XCTAssertNil(chat.statusLine(channelId: "c7"))

        _ = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: server)
        chat.coreDidChange(.agentTyping(channelId: "c7", taskId: nil, agentName: nil, active: false))
        XCTAssertNil(chat.statusLine(channelId: "c7"))
    }

    // MARK: - The computer's saved state

    func testASentMessageWaitsForTheComputerThenFollowsIt_ADEV1286() async throws {
        let computer = Computer()
        let chat = try chat(computer)
        chat.rememberMessagesMode(.polling)
        _ = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: server)
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .waitingForComputer, "at once, not \"working\"")

        await chat.refreshComputer(channelId: "c7")
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .waitingForComputer, "the server has yet to hear of it")

        computer.status = .init(state: .working, agentName: "Claude")
        await chat.refreshComputer(channelId: "c7")
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .working(agent: "Claude"))

        computer.status = .init(state: .offline, agentName: "Claude")
        await chat.refreshComputer(channelId: "c7")
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .computerOffline)

        computer.status = nil
        await chat.refreshComputer(channelId: "c7")
        XCTAssertNil(chat.statusLine(channelId: "c7"), "answered")
    }

    func testTheStateIsReadWhenAConversationOpensAndOnEachStep_ADEV1286() async throws {
        let computer = Computer()
        computer.status = .init(state: .waiting, agentName: nil)
        let chat = try chat(computer)
        chat.rememberMessagesMode(.polling)
        let panel = _Concurrency.Task { await chat.watchComputer(channelId: "c7") }
        await settle { chat.statusLine(channelId: "c7") != nil }
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .waitingForComputer)

        computer.status = .init(state: .working, agentName: "Claude")
        chat.coreDidChange(.chatComputer(channelId: "c7"))
        await settle { chat.statusLine(channelId: "c7") == .working(agent: "Claude") }
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .working(agent: "Claude"))
        panel.cancel()
        await panel.value
        let reads = computer.reads
        chat.coreDidChange(.chatComputer(channelId: "c7"))
        try await _Concurrency.Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(computer.reads, reads, "a closed conversation is not read")
    }

    /// Nobody who left the choice alone costs the server a request for each conversation opened.
    func testNobodyElseIsAskedAbout_ADEV1286() async throws {
        let computer = Computer()
        let chat = try chat(computer)
        let panel = _Concurrency.Task { await chat.watchComputer(channelId: "c7") }
        try await _Concurrency.Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(computer.reads, 0)
        // Heard late, with the conversation open: read then.
        chat.rememberMessagesMode(.polling)
        await settle { computer.reads > 0 }
        XCTAssertEqual(computer.reads, 1)
        panel.cancel()
    }

    func testTheCoresAnswerReads_ADEV1286() throws {
        let json = #"{"enabled":true,"computer":{"online":true,"lastSeenAt":"2026-12-26T10:00:00.000Z","name":"Mac"},"status":{"state":"working","agentName":"Claude"}}"#
        let read = try JSONDecoder().decode(ChatComputerStatus.self, from: Data(json.utf8))
        XCTAssertEqual(read.status, .init(state: .working, agentName: "Claude"))
        let quiet = #"{"enabled":false,"computer":{"online":false,"lastSeenAt":null,"name":null},"status":null}"#
        XCTAssertNil(try JSONDecoder().decode(ChatComputerStatus.self, from: Data(quiet.utf8)).status)
    }

    // MARK: - The settings row

    /// The whole command, as web's `MessagesRunner.tsx` gives it. 1.2 is the first that starts at
    /// sign-in on Windows too, and a plain @1 could run an older copy already on the computer.
    func testTheSetupCommandIsWebs_ADEV1316() {
        XCTAssertEqual(MessagesRunnerSection.command,
                       "npx --yes --package=@gracefultools/astrid-sdk@1.2 astrid-agent chat --install")
    }

    /// The command asks for credentials, so the step beside it says to create them first.
    func testTheRunStepSaysToCreateCredentials_ADEV1315() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(english.localizedString(forKey: "chat.computer.step_run", value: nil, table: nil),
                       "Create credentials, then run this command on that computer and paste them when it asks.")
    }

    func testTheRowIsOfferedOnlyWhenTheServerOffersIt_ADEV1286() async {
        let service = FakeAgentHubService()
        var heard: [AgentExecutionMode?] = []
        let model = AgentHubModel(service: service, onMessagesMode: { heard.append($0) })
        await model.load()
        XCTAssertNil(model.messagesMode)

        await model.selectMessages(.user)
        XCTAssertTrue(service.updateModeCalls.isEmpty, "nothing to choose")

        service.modesResult = .success(AgentModesResponse(agents: [], modes: ["astrid": .polling], meta: nil))
        await model.load()
        XCTAssertTrue(model.ownComputerAnswersMessages, "chosen on another device")
        XCTAssertEqual(heard, [nil, .polling])
    }

    func testChoosingWritesAstridsModeAndRollsBackWhenRefused_ADEV1286() async {
        let service = FakeAgentHubService()
        var heard: [AgentExecutionMode?] = []
        let model = AgentHubModel(service: service, onMessagesMode: { heard.append($0) })
        model.modes = ["astrid": .api]
        service.updateModeResult = .success(AgentModesResponse(agents: [], modes: ["astrid": .polling], meta: nil))
        await model.selectMessages(.user)
        XCTAssertEqual(service.updateModeCalls.map(\.agent), ["astrid"])
        XCTAssertEqual(service.updateModeCalls.map(\.mode), [.polling])
        XCTAssertEqual(heard, [.polling], "the next send already knows")

        service.updateModeResult = .failure(AstridAPIError.httpError(statusCode: 403, message: "off"))
        await model.selectMessages(.astrid)
        XCTAssertEqual(model.messagesMode, .polling)
        XCTAssertNotNil(model.actionErrorMessage)
        XCTAssertEqual(heard, [.polling])
    }
}
