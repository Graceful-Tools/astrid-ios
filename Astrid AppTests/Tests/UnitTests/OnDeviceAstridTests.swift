//  OnDeviceAstridTests.swift
//  Regression for task 8dded037 — Astrid must answer on device (Apple Intelligence) on Mac too.
//
//  The rule lived inline in iOS's chat input, so the Mac chat never ran it: with Apple Foundation
//  Models chosen as the agent, @mentioning Astrid on Mac did nothing. Both act on what astrid-core
//  decided when the message was sent now (ADEV-1297, ADEV-1562), and these pin what the on-device
//  model is asked, and when.

import XCTest
@testable import Astrid_App

@MainActor
final class OnDeviceAstridTests: DefaultsTestCase {

    private let ready = OnDeviceAstrid.Device(onDeviceChosen: true, onDeviceAvailable: true)

    /// What the on-device model is asked about each message, sent in `channel` with it ready.
    private func assertAsked(_ expected: [String], _ content: String, in channel: String,
                             line: UInt = #line) async throws {
        let core = try AskAstridFixture.core()
        let chat = ChatService(core: { core }, defaults: defaults)
        let sent = try await chat.sendMessage(channelId: channel, content: content, askAstrid: ready)
        var prompts: [String] = []
        await OnDeviceAstrid.answerIfChosen(channelId: channel, sent: sent, chat: chat,
                                            generate: { prompts.append($0); return nil })
        XCTAssertEqual(prompts, expected, "\(channel) \"\(content)\"", line: line)
    }

    func testAnswersWhenMentionedInAListChannel() async throws {
        try await assertAsked(["what is due today?"], "@[Astrid](u1) what is due today?", in: "c3")
        try await assertAsked(["hi"], "@[astrid](u1) hi", in: "c3")
    }

    /// In a personal channel she is the only other participant, so every message is for her.
    func testAnswersEveryMessageInAPersonalChannel() async throws {
        try await assertAsked(["what is due today?"], "what is due today?", in: "c7")
    }

    /// The report, for somebody whose assistant is the on-device model: the question in a list of
    /// one, and the "Yes" to what she asked, each asked of the model once.
    func testAnswersWithoutAMentionInAListOfOneAndAfterHerQuestion_ADEV1562() async throws {
        try await assertAsked(["what is due?"], "what is due?", in: "c1")
        try await assertAsked(["Yes"], "Yes", in: "c2")
    }

    /// A message to other people, or to another agent, is not hers to answer.
    func testStaysQuietWhenTheMessageIsForSomebodyElse() async throws {
        try await assertAsked([], "morning all", in: "c3")
        try await assertAsked([], "@[Claude](ai-agent-claude) hi", in: "c1")
    }

    /// The model should read what a person would — not the mention markup.
    func testStripsEveryMentionAndTrims() async throws {
        try await assertAsked(["ping"], "  @[Astrid](u1) ping @[Bob](u2)  ", in: "c3")
    }

    /// A bare mention leaves nothing to ask, so nobody is prompted with "".
    func testMentionOnlyMessageAsksNobody_ADEV1297() async throws {
        try await assertAsked([], "@[Astrid](u1)", in: "c3")
    }

    /// A send that asked nobody was decided by nobody, so nothing answers it here.
    func testASendThatAsksNobodyIsNotAnswered_ADEV1562() async throws {
        let core = try AskAstridFixture.core()
        let chat = ChatService(core: { core }, defaults: defaults)
        let sent = try await chat.sendMessage(channelId: "c7", content: "photo.jpg")
        XCTAssertNil(sent.astridReply)
        await OnDeviceAstrid.answerIfChosen(channelId: "c7", sent: sent, chat: chat,
                                            generate: { _ in XCTFail("nobody was asked"); return nil })
    }
}
