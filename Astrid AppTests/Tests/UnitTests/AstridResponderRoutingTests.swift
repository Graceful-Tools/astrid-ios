//  AstridResponderRoutingTests.swift
//  Regression for task 9dce4c73 — Astrid never answered a chat @mention when a SERVER-SIDE agent
//  was the selected assistant — and for ADEV-1562: in a list with nobody else in it she answered
//  neither a question nor the "Yes" to what she asked back, until she was mentioned.
//
//  The first was invisible in the code because two different situations shared one `return`:
//
//    - the message was not addressed to Astrid    → correct silence
//    - it WAS, but we cannot answer it here       → the bug
//
//  These pin the three-way answer, and in particular that "addressed to her but we cannot" routes
//  to the server rather than going quiet. The rule is astrid-core's `astridReply` (ADEV-1297). A
//  send answers with what it decided, and that is what the app acts on, so these send.

import XCTest
@testable import Astrid_App

@MainActor
final class AstridResponderRoutingTests: DefaultsTestCase {

    private func assertAnswers(_ expected: OnDeviceAstrid.Reply.Responder, _ content: String, in channel: String,
                               chosen: Bool, available: Bool, _ why: String = "", line: UInt = #line) async throws {
        let reply = try await AskAstridFixture.reply(to: content, in: channel, defaults: defaults,
                                                     chosen: chosen, available: available)
        XCTAssertEqual(reply?.responder, expected, "\(channel) \"\(content)\" \(why)", line: line)
    }

    // MARK: - Without a mention (ADEV-1562)

    func testInAListOfOneAMessageIsHersWithoutAMention_ADEV1562() async throws {
        try await assertAnswers(.server, "what is due?", in: "c1", chosen: false, available: true)
        try await assertAnswers(.onDevice, "what is due?", in: "c1", chosen: true, available: true)
        try await assertAnswers(.server, "what is due?", in: "c1", chosen: true, available: false)
    }

    func testTheAnswerToHerQuestionIsHersInASharedList_ADEV1562() async throws {
        try await assertAnswers(.server, "Yes", in: "c2", chosen: false, available: true)
        try await assertAnswers(.onDevice, "Yes", in: "c2", chosen: true, available: true)
        try await assertAnswers(.nobody, "Yes", in: "c3", chosen: false, available: true, "Ann asked")
    }

    /// Only the first message after her question answers it; the next is talk between people.
    func testOnlyTheMessageRightAfterHerQuestionAnswersIt_ADEV1562() async throws {
        let core = try AskAstridFixture.core()
        let chat = ChatService(core: { core }, defaults: defaults)
        let device = OnDeviceAstrid.Device(onDeviceChosen: false, onDeviceAvailable: true)
        let yes = try await chat.sendMessage(channelId: "c2", content: "Yes", askAstrid: device)
        XCTAssertEqual(yes.astridReply, .init(responder: .server, prompt: "Yes"))
        let next = try await chat.sendMessage(channelId: "c2", content: "morning all", askAstrid: device)
        XCTAssertEqual(next.astridReply?.responder, .nobody)
        let reply = try await chat.sendMessage(channelId: "c2", content: "and squats", replyToId: "m1",
                                               askAstrid: device)
        XCTAssertEqual(reply.astridReply?.responder, .server, "a reply to her question")
    }

    func testAMessageThatMentionsClaudeIsNotAnsweredByAstrid_ADEV1562() async throws {
        for channel in ["c1", "c2"] {
            for chosen in [true, false] {
                try await assertAnswers(.nobody, "@[Claude](ai-agent-claude) hi", in: channel,
                                        chosen: chosen, available: true)
            }
        }
    }

    // MARK: - Addressed to her, and not answerable here

    /// A server-side agent is selected. She is still being asked, so somebody has to answer —
    /// and it cannot be this device.
    func testHandsOffToTheServerWhenAnotherAgentIsSelected() async throws {
        try await assertAnswers(.server, "@[Astrid](u1) what is due today?", in: "c3", chosen: false, available: true)
    }

    /// Selected, but the model is unavailable — older OS, unsupported hardware, or Apple
    /// Intelligence switched off. Same conclusion: not answerable here.
    func testHandsOffToTheServerWhenTheModelIsUnavailable() async throws {
        try await assertAnswers(.server, "@[Astrid](u1) hi", in: "c7", chosen: true, available: false)
    }

    /// A personal channel is entirely hers, so an unanswerable message there hands off too —
    /// no @mention required.
    func testHandsOffInAPersonalChannelWithoutAMention() async throws {
        try await assertAnswers(.server, "what is due today?", in: "c7", chosen: false, available: true)
    }

    // MARK: - What must NOT change

    /// The on-device path is still preferred whenever it can run. Handing this to the server
    /// would give up the privacy and latency that on-device Astrid exists for.
    func testStillAnswersOnDeviceWhenItCan() async throws {
        try await assertAnswers(.onDevice, "@[Astrid](u1) hi", in: "c3", chosen: true, available: true)
    }

    /// Chatter between people in a shared list is not addressed to her, whether or not the
    /// on-device model is ready. This is the case that must stay silent — routing it to the server
    /// would make Astrid answer conversations she was never part of.
    func testStaysQuietWhenSheWasNotAddressedAtAll() async throws {
        try await assertAnswers(.nobody, "morning all", in: "c3", chosen: false, available: false)
        try await assertAnswers(.nobody, "morning all", in: "c3", chosen: true, available: true)
    }
}
