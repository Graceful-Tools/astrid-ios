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
        var answeredBy: String?
        var reads = 0
        func answer() -> ChatComputerStatus {
            reads += 1
            return ChatComputerStatus(enabled: enabled, answeredBy: answeredBy,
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

    func testThisDeviceDoesNotAnswerWhenThePersonsComputerDoes_ADEV1286() async throws {
        let chat = try chat()
        chat.remember(AIAssistantSettings(defaultAgentId: kAppleFoundationModelId, preferredService: nil))
        func responder() async throws -> OnDeviceAstrid.Reply.Responder? {
            try await chat.sendMessage(channelId: "c7", content: "hi",
                                       askAstrid: .now(chat: chat, onDeviceAvailable: true)).astridReply?.responder
        }
        let unchanged = try await responder()
        XCTAssertEqual(unchanged, .onDevice, "nobody who has not changed the choice loses Apple Intelligence")
        chat.rememberMessagesMode(.polling)
        let ownComputer = try await responder()
        XCTAssertEqual(ownComputer, .server, "the server calls no provider then; it hands it to the computer")
        chat.rememberMessagesMode(.api)
        let back = try await responder()
        XCTAssertEqual(back, .onDevice)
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
        try await chat.deleteMessage(id: sent.message.id, channelId: "c7")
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

    // MARK: - The organization's service answers (ADEV-1388)

    private static let answeredByService = #"{"agents":[],"modes":{"claude":"api"},"messagesAnsweredBy":"service"}"#

    func testNoOnDeviceAnswerWhenTheServiceAnswers_ADEV1388() async throws {
        let chat = try chat()
        chat.remember(AIAssistantSettings(defaultAgentId: kAppleFoundationModelId, preferredService: nil))
        func now() -> OnDeviceAstrid.Device { .now(chat: chat, onDeviceAvailable: true) }
        XCTAssertTrue(now().onDeviceChosen, "every other server is as before")

        chat.rememberMessagesMode(nil, byService: true)
        XCTAssertFalse(now().onDeviceChosen)
        let sent = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: now())
        await OnDeviceAstrid.answerIfChosen(
            channelId: "c7", sent: sent, chat: chat,
            generate: { _ in XCTFail("this device must not answer"); return nil })

        chat.rememberMessagesMode(nil)
        XCTAssertTrue(now().onDeviceChosen, "the server stopped running it for everyone")
    }

    func testWhoAnswersIsKeptAcrossLaunchesAndForgottenAtSignOut_ADEV1388() throws {
        let first = try chat()
        first.rememberMessagesMode(nil, byService: true)
        XCTAssertTrue(try chat().isServiceAnswering)
        XCTAssertFalse(first.isOwnComputerChosen)
        first.forgetAIAssistantSettings()
        XCTAssertFalse(try chat().isServiceAnswering)
    }

    func testAConversationFollowsTheServiceAndNamesNoComputer_ADEV1388() async throws {
        let computer = Computer()
        (computer.enabled, computer.answeredBy) = (false, "service")
        let chat = try chat(computer)
        chat.rememberMessagesMode(nil, byService: true)
        _ = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: server)
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .waitingForService)
        await chat.refreshComputer(channelId: "c7")
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .waitingForService, "the server has yet to hear of it")

        computer.status = .init(state: .working, agentName: nil)
        await chat.refreshComputer(channelId: "c7")
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .working(agent: Brand.appName))

        computer.status = .init(state: .offline, agentName: nil)
        await chat.refreshComputer(channelId: "c7")
        XCTAssertEqual(chat.statusLine(channelId: "c7"), .serviceOffline)

        computer.status = nil
        await chat.refreshComputer(channelId: "c7")
        XCTAssertNil(chat.statusLine(channelId: "c7"), "answered")

        for line in [ChatStatusLine.waitingForService, .serviceOffline] {
            XCTAssertTrue(line.text.contains(Brand.appName), line.text)
            XCTAssertFalse(line.text.localizedCaseInsensitiveContains("computer"), line.text)
        }
    }

    func testSettingsSayTheServiceAnswersAndOfferNoChoice_ADEV1388() async throws {
        let service = FakeAgentHubService()
        var heard: [Bool] = []
        let model = AgentHubModel(service: service, onMessagesMode: { heard.append($1) })
        await model.load()
        XCTAssertFalse(model.serviceAnswersMessages)
        XCTAssertTrue(model.usesAssistantModel)

        service.modesResult = .success(
            try JSONDecoder().decode(AgentModesResponse.self, from: Data(Self.answeredByService.utf8)))
        await model.load()
        XCTAssertTrue(model.serviceAnswersMessages)
        XCTAssertNil(model.messagesMode, "nothing to choose")
        XCTAssertFalse(model.usesAssistantModel, "no model to pick for it either")
        XCTAssertEqual(heard, [false, true], "the next send already knows")
        XCTAssertTrue(MessagesRunnerSection.serviceNote.contains(Brand.appName))
        XCTAssertFalse(MessagesRunnerSection.serviceNote.contains("Claude"))
    }

    // MARK: - The settings row

    /// The whole command, as web's `MessagesRunner.tsx` gives it. 1.6 is the first with Codex, and
    /// a plain @1 could run an older copy already on the computer. Claude is named too: without
    /// `--harness` a computer set up with Copilot would keep it.
    func testTheSetupCommandIsWebs_ADEV1396_ADEV1546() {
        let install = "npx --yes --package=@gracefultools/astrid-sdk@1.6 astrid-agent chat --install"
        XCTAssertEqual(MessagesAgent.all.map(\.command),
                       ["\(install) --harness claude", "\(install) --harness copilot", "\(install) --harness codex"])
    }

    /// Only the agents web's runner accepts, Claude Code first and so chosen by default.
    func testTheAgentsAreTheRunnersOwn_ADEV1396_ADEV1546() {
        XCTAssertEqual(MessagesAgent.all.map(\.harness), ["claude", "copilot", "codex"])
        XCTAssertEqual(MessagesAgent.all.map(\.name), ["Claude Code", "GitHub Copilot", "Codex"])
    }

    /// Codex takes the shared first step and is paid for by the person's ChatGPT plan.
    func testCodexsStepsNameCodexAndChatGPT_ADEV1546() throws {
        let codex = try XCTUnwrap(MessagesAgent.all.first { $0.harness == "codex" })
        XCTAssertEqual(codex.installStep, String(format: NSLocalizedString("chat.computer.install_agent", comment: ""), "Codex"))
        XCTAssertTrue(codex.note.contains("ChatGPT"), codex.note)
        XCTAssertNil(codex.modelNote, "the line about Opus is Claude's")
    }

    func testTheSetupNamesTheChosenAgent_ADEV1396() throws {
        let claude = try XCTUnwrap(MessagesAgent.all.first)
        let copilot = try XCTUnwrap(MessagesAgent.all.first { $0.harness == "copilot" })
        XCTAssertTrue(claude.installStep.contains("Claude Code"))
        XCTAssertFalse(claude.note.contains("Claude Code"), "the plan is Claude's, as web says")
        XCTAssertTrue(claude.note.contains("Claude"))
        XCTAssertEqual(claude.modelNote?.contains("Opus"), true)
        XCTAssertTrue(copilot.note.contains("GitHub Copilot"), copilot.note)
        for words in [copilot.installStep, copilot.note] {
            XCTAssertTrue(words.contains("Copilot"), words)
            XCTAssertFalse(words.contains("Claude"), words)
        }
        XCTAssertNil(copilot.modelNote, "the line about Opus is Claude's")
    }

    /// Copilot's helper signs in through GitHub's command line, not through Copilot's own program.
    func testCopilotsFirstStepIsGitHubsSignIn_ADEV1437() throws {
        let steps = Dictionary(uniqueKeysWithValues: MessagesAgent.all.map { ($0.harness, $0.installStep) })
        XCTAssertEqual(steps["copilot"], NSLocalizedString("chat.computer.install_copilot", comment: ""))
        XCTAssertEqual(steps["copilot"]?.contains("gh auth login"), true)
        XCTAssertEqual(steps["claude"]?.contains("gh auth login"), false, "Claude Code keeps the shared step")
        XCTAssertEqual(steps["claude"], String(format: NSLocalizedString("chat.computer.install_agent", comment: ""), "Claude Code"))

        for language in Bundle.main.localizations where language != "Base" {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let step = try XCTUnwrap(Bundle(path: path))
                .localizedString(forKey: "chat.computer.install_copilot", value: "missing", table: nil)
            XCTAssertTrue(step.contains("gh auth login"), "\(language): \(step)")
            XCTAssertFalse(step.contains("%"), "\(language) takes no name")
        }
    }

    /// In every language the words take the name, and none has one agent's name written in.
    func testNoLanguageFixesTheAgent_ADEV1396() throws {
        for language in Bundle.main.localizations where language != "Base" {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let words = try XCTUnwrap(Bundle(path: path))
            func word(_ key: String) -> String {
                words.localizedString(forKey: "chat.computer.\(key)", value: "missing", table: nil)
            }
            for key in ["install_agent", "agent_note"] {
                XCTAssertTrue(word(key).contains("%1$@"), "\(language) \(key)")
                XCTAssertFalse(word(key).contains("Claude"), "\(language) \(key)")
            }
            XCTAssertNotEqual(word("which_agent"), "missing", language)
            XCTAssertTrue(word("model_note").contains("--model sonnet"), language)
        }
    }

    /// The command asks for credentials, so the step beside it says to create them first.
    func testTheRunStepSaysToCreateCredentials_ADEV1315() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(english.localizedString(forKey: "chat.computer.step_run", value: nil, table: nil),
                       "Create credentials, then run this command on that computer and paste them when it asks.")
    }

    // MARK: - The agent the computer answers with (ADEV-1763)

    private func computer(_ harness: String) throws -> ChatComputerStatus.Computer {
        let json = #"{"enabled":true,"computer":{"online":true,"lastSeenAt":null,"name":null\#(harness)},"status":null}"#
        return try JSONDecoder().decode(ChatComputerStatus.self, from: Data(json.utf8)).computer
    }

    func testThePickerStartsOnTheAgentTheComputerAnswersWith_ADEV1763() throws {
        let codex = try computer(#","harness":"codex""#)
        XCTAssertEqual(MessagesAgent.shown(picked: nil, computer: codex).name, "Codex")
        for other in ["", #","harness":null"#, #","harness":"somebody-new""#] {
            let unknown = try computer(other)
            XCTAssertEqual(MessagesAgent.shown(picked: nil, computer: unknown).name, "Claude Code", other)
            XCTAssertNil(MessagesAgent.all[2].stillAnswers(unknown), "nothing is known to say")
        }
        XCTAssertEqual(MessagesAgent.shown(picked: nil, computer: nil).name, "Claude Code")
    }

    func testPickingAnotherAgentSaysWhichOneStillAnswers_ADEV1763() throws {
        let codex = try computer(#","harness":"codex""#)
        let claude = MessagesAgent.all[0]
        XCTAssertEqual(MessagesAgent.shown(picked: claude, computer: codex), claude)
        XCTAssertEqual(claude.stillAnswers(codex),
                       String(format: NSLocalizedString("chat.computer.still_answers", comment: ""), "Codex"))
        XCTAssertEqual(claude.stillAnswers(codex)?.contains("Codex"), true)
        XCTAssertNil(claude.stillAnswers(try computer(#","harness":"claude""#)), "gone once they match")
    }

    /// The server names no computer until "I run it" is saved, so nothing is read before that.
    func testTheComputerIsReadOnceIRunItIsSaved_ADEV1763() async throws {
        let service = FakeAgentHubService()
        service.computerResult = .success(try computer(#","harness":"codex""#))
        service.updateModeResult = .success(AgentModesResponse(agents: [], modes: ["astrid": .polling], meta: nil))
        let model = AgentHubModel(service: service, onMessagesMode: { _, _ in })
        model.modes = ["astrid": .api]
        XCTAssertFalse(model.canReadMessagesComputer)
        var whileSaving: Bool?
        service.onUpdateMode = { _, _ in whileSaving = model.canReadMessagesComputer }
        await model.selectMessages(.user)
        XCTAssertEqual(whileSaving, false)
        XCTAssertTrue(model.canReadMessagesComputer)
        XCTAssertFalse(model.hasReadMessagesComputer, "the picker waits for the first answer")

        await model.loadMessagesComputer()
        XCTAssertTrue(model.hasReadMessagesComputer)
        XCTAssertEqual(MessagesAgent.answering(model.messagesComputer)?.harness, "codex")
    }

    func testAFailedReadStillShowsThePicker_ADEV1763() async {
        let service = FakeAgentHubService()
        service.computerResult = .failure(AstridAPIError.httpError(statusCode: 500, message: "down"))
        let model = AgentHubModel(service: service, onMessagesMode: { _, _ in })
        let answered = await model.loadMessagesComputer()
        XCTAssertFalse(answered)
        XCTAssertTrue(model.hasReadMessagesComputer)
    }

    func testTheRowIsOfferedOnlyWhenTheServerOffersIt_ADEV1286() async {
        let service = FakeAgentHubService()
        var heard: [AgentExecutionMode?] = []
        let model = AgentHubModel(service: service, onMessagesMode: { mode, _ in heard.append(mode) })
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
        let model = AgentHubModel(service: service, onMessagesMode: { mode, _ in heard.append(mode) })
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
