//  AstridResponderRoutingTests.swift
//  Regression for task 9dce4c73 — Astrid never answered a chat @mention when a SERVER-SIDE agent
//  was the selected assistant.
//
//  The bug was invisible in the code because two different situations shared one `return`:
//
//    - the message was not addressed to Astrid    → correct silence
//    - it WAS, but we cannot answer it here       → the bug
//
//  These pin the three-way answer, and in particular that "addressed to her but we cannot" routes
//  to the server rather than going quiet. The rule is astrid-core's `astridReply` (ADEV-1297);
//  every case is also in its fixture, `astrid-reply.json`.

import XCTest
@testable import Astrid_App

final class AstridResponderRoutingTests: XCTestCase {

    private func responder(chosen: Bool, available: Bool,
                           _ content: String, listId: String?) -> OnDeviceAstrid.Reply.Responder {
        OnDeviceAstrid.reply(to: content, listId: listId,
                             device: .init(onDeviceChosen: chosen, onDeviceAvailable: available)).responder
    }

    // MARK: - The case the task is about

    /// A server-side agent is selected. She is still being asked, so somebody has to answer —
    /// and it cannot be this device.
    func testHandsOffToTheServerWhenAnotherAgentIsSelected() {
        XCTAssertEqual(responder(chosen: false, available: true,
                                 "@[Astrid](u1) what is due today?", listId: "list-1"), .server)
    }

    /// Selected, but the model is unavailable — older OS, unsupported hardware, or Apple
    /// Intelligence switched off. Same conclusion: not answerable here.
    func testHandsOffToTheServerWhenTheModelIsUnavailable() {
        XCTAssertEqual(responder(chosen: true, available: false, "@[Astrid](u1) hi", listId: nil), .server)
    }

    /// A personal channel is entirely hers, so an unanswerable message there hands off too —
    /// no @mention required.
    func testHandsOffInAPersonalChannelWithoutAMention() {
        XCTAssertEqual(responder(chosen: false, available: true, "what is due today?", listId: nil), .server)
    }

    // MARK: - What must NOT change

    /// The on-device path is still preferred whenever it can run. Handing this to the server
    /// would give up the privacy and latency that on-device Astrid exists for.
    func testStillAnswersOnDeviceWhenItCan() {
        XCTAssertEqual(responder(chosen: true, available: true, "@[Astrid](u1) hi", listId: "list-1"), .onDevice)
    }

    /// Chatter between people in a list channel is not addressed to her. This is the case that
    /// must stay silent — routing it to the server would make Astrid answer conversations she
    /// was never part of, which is worse than the bug being fixed.
    func testStaysQuietWhenSheWasNotAddressedAtAll() {
        XCTAssertEqual(responder(chosen: false, available: false, "morning all", listId: "list-1"), .nobody)
    }

    /// Not addressed to her stays silent even when the on-device model is ready and waiting.
    func testStaysQuietWithoutAMentionEvenWhenTheModelIsReady() {
        XCTAssertEqual(responder(chosen: true, available: true, "morning all", listId: "list-1"), .nobody)
    }
}
