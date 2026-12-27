//  OnDeviceAstridTests.swift
//  Regression for task 8dded037 — Astrid must answer on device (Apple Intelligence) on Mac too.
//
//  The rule lived inline in iOS's chat input, so the Mac chat never ran it: with Apple Foundation
//  Models chosen as the agent, @mentioning Astrid on Mac did nothing. Both ask astrid-core's
//  `astridReply` now (ADEV-1297), and these pin what the on-device model is asked, and when.

import XCTest
@testable import Astrid_App

final class OnDeviceAstridTests: XCTestCase {

    /// The answer with the on-device model chosen and ready, unless a test says otherwise.
    private func reply(_ content: String, listId: String?,
                       chosen: Bool = true, available: Bool = true) -> OnDeviceAstrid.Reply {
        OnDeviceAstrid.reply(to: content, listId: listId,
                             device: .init(onDeviceChosen: chosen, onDeviceAvailable: available))
    }

    func testAnswersWhenMentionedInAListChannel() {
        XCTAssertEqual(reply("@[Astrid](u1) what is due today?", listId: "list-1"),
                       .init(responder: .onDevice, prompt: "what is due today?"))
    }

    /// In a personal channel she is the only other participant, so every message is for her.
    func testAnswersEveryMessageInAPersonalChannel() {
        XCTAssertEqual(reply("what is due today?", listId: nil),
                       .init(responder: .onDevice, prompt: "what is due today?"))
        XCTAssertEqual(reply("hello", listId: "my-tasks"), .init(responder: .onDevice, prompt: "hello"))
    }

    /// A message to other people in a list channel is not hers to answer.
    func testStaysQuietInAListChannelWithoutAMention() {
        XCTAssertEqual(reply("morning all", listId: "list-1"), .init(responder: .nobody, prompt: ""))
    }

    /// Another agent is selected — the on-device path must not answer over it.
    func testStaysQuietWhenTheOnDeviceModelIsNotSelected() {
        XCTAssertNotEqual(reply("@[Astrid](u1) hi", listId: nil, chosen: false).responder, .onDevice)
    }

    /// Selected but unavailable (older OS / unsupported hardware): stay quiet rather than fail.
    func testStaysQuietWhenTheModelIsUnavailable() {
        XCTAssertNotEqual(reply("@[Astrid](u1) hi", listId: nil, available: false).responder, .onDevice)
    }

    func testMentionIsCaseInsensitiveForTheMarkup() {
        XCTAssertEqual(reply("@[astrid](u1) hi", listId: "list-1").responder, .onDevice)
    }

    /// The model should read what a person would — not the mention markup.
    func testStripsEveryMentionAndTrims() {
        XCTAssertEqual(reply("  @[Astrid](u1) ping @[Bob](u2)  ", listId: "list-1").prompt, "ping")
    }

    /// A bare mention leaves nothing to ask, so nobody is prompted with "".
    func testMentionOnlyMessageAsksNobody_ADEV1297() {
        XCTAssertEqual(reply("@[Astrid](u1)", listId: "list-1"), .init(responder: .nobody, prompt: ""))
        XCTAssertEqual(reply("@[Astrid](u1)", listId: "list-1", chosen: false),
                       .init(responder: .nobody, prompt: ""))
    }
}
