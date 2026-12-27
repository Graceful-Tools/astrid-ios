//  AskAstridOnDeliveryTests.swift
//  Regression for ADEV-1303 — a message to Astrid delivered after the app was closed got no reply.
//
//  The app asked for her reply itself, straight after the send: the question was lost with the app,
//  and it named the message by its temporary id, which the server does not know. The question is
//  the core's now, journaled with the message. Each test runs a real core with no network, so what
//  is queued stays in the journal to be counted.

import AstridCore
import XCTest
@testable import Astrid_App

@MainActor
final class AskAstridOnDeliveryTests: DefaultsTestCase {

    private let server = OnDeviceAstrid.Device(onDeviceChosen: false, onDeviceAvailable: true)
    private let here = OnDeviceAstrid.Device(onDeviceChosen: true, onDeviceAvailable: true)

    private func core(at path: String = ":memory:") throws -> CoreSession {
        let session = try CoreSession(cachePath: path, baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var seed = CoreCommand(kind: "seedCache")
        seed.set("channels", [
            ChatChannel(id: "c1", listId: "l1"),
            ChatChannel(id: "c7", virtualKey: "virtual-chat:me:my-tasks"),
        ])
        _ = try session.runBlocking(seed, as: JSONValue.self)
        return session
    }

    private func chat(_ core: CoreSession) -> ChatService {
        let defaults = self.defaults!
        return ChatService(core: { core }, defaults: defaults)
    }

    /// How many writes wait in the journal: the message, and the question behind it.
    private func assertQueued(_ core: CoreSession, _ expected: Int, _ message: String = "", line: UInt = #line) async throws {
        struct Stats: Decodable { let pending: Int; let running: Int }
        let stats = try await core.run(CoreCommand(kind: "outboxStats"), as: Stats.self)
        XCTAssertEqual(stats.pending + stats.running, expected, message, line: line)
    }

    // MARK: - The report

    func testTheQuestionWaitsWithTheMessageAcrossARestart_ADEV1303() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("ask-astrid-\(UUID().uuidString).db").path
        defer { try? FileManager.default.removeItem(atPath: path) }

        let before = try core(at: path)
        _ = try await chat(before).sendMessage(channelId: "c1", content: "@[Astrid](a1) what is due?",
                                               askAstrid: server)
        before.stop()

        try await assertQueued(core(at: path), 2, "the message and its question, after a relaunch")
    }

    // MARK: - Who is asked

    func testOnlyAMessageTheServerIsToAnswerQueuesAQuestion_ADEV1303() async throws {
        for (channel, content, device, expected) in [
            ("c7", "plan the week", server, 2),
            ("c1", "morning all", server, 1),
            ("c7", "plan the week", here, 1),
            // A photo's caption is a message like any other; the photos after it have no words.
            ("c7", "", server, 1),
        ] {
            let core = try core()
            _ = try await chat(core).sendMessage(channelId: channel, content: content, askAstrid: device)
            try await assertQueued(core, expected, "\(channel) \"\(content)\" \(device)")
        }
    }

    // MARK: - After the send

    /// The core has asked already. A second request from the app would be the old bug again.
    func testNothingMoreIsAskedWhenTheServerAnswers_ADEV1303() async throws {
        let core = try core()
        let chat = chat(core)
        let sent = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: server)
        await OnDeviceAstrid.answerIfChosen(
            channelId: "c7", content: "hi", listId: nil, messageId: sent.id, device: server, chat: chat,
            generate: { _ in XCTFail("the server is the one to answer"); return nil })
        try await assertQueued(core, 2)
    }

    /// Chosen, ready, and no answer came: the server is asked, about a message whose id is still
    /// temporary.
    func testAFailedAnswerOnTheDeviceIsQueuedForTheServer_ADEV1303() async throws {
        let core = try core()
        let chat = chat(core)
        let sent = try await chat.sendMessage(channelId: "c7", content: "hi", askAstrid: here)
        XCTAssertTrue(sent.isPending)
        try await assertQueued(core, 1)
        var prompts: [String] = []
        await OnDeviceAstrid.answerIfChosen(
            channelId: "c7", content: "hi", listId: nil, messageId: sent.id, device: here, chat: chat,
            generate: { prompts.append($0); return nil })
        XCTAssertEqual(prompts, ["hi"])
        try await assertQueued(core, 2)
    }

    // MARK: - What the device knows without asking

    /// A send reads the choice rather than fetching it, so it holds offline and after a relaunch.
    func testTheChosenAssistantIsKnownAcrossLaunchesAndForgottenAtSignOut_ADEV1303() throws {
        let core = try core()
        let first = chat(core)
        XCTAssertFalse(first.isOnDeviceAstridChosen, "never heard is no: the server decides")

        first.remember(AIAssistantSettings(defaultAgentId: kAppleFoundationModelId, preferredService: nil))
        XCTAssertTrue(chat(core).isOnDeviceAstridChosen)

        first.remember(AIAssistantSettings(defaultAgentId: "ai-agent-claude", preferredService: nil))
        XCTAssertFalse(chat(core).isOnDeviceAstridChosen)

        first.remember(AIAssistantSettings(defaultAgentId: kAppleFoundationModelId, preferredService: nil))
        first.forgetAIAssistantSettings()
        XCTAssertFalse(chat(core).isOnDeviceAstridChosen)
    }
}
