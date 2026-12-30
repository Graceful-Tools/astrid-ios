//  OnDeviceAstrid.swift
//  Asking Astrid to answer a chat message, on device or through the server — shared by iOS and Mac.
//
//  This lived inline in iOS's ChatInputView, so the Mac chat never triggered it: with Apple
//  Foundation Models chosen as the default agent, @mentioning Astrid on Mac did nothing at all
//  (task 8dded037). Whether a message is hers, who answers it and what they are asked is
//  astrid-core's rule (`astrid_rules::astrid_reply`, ADEV-1292), shared with every client; this
//  file only acts on the answer.
import Foundation
import os.log

private let logger = Logger(subsystem: Brand.logSubsystem, category: "OnDeviceAstrid")

enum OnDeviceAstrid {

    /// Who answers a message, and what they are asked.
    nonisolated struct Reply: Decodable, Equatable, Sendable {
        /// "We cannot answer here" and "there is nothing to answer" are separate cases: when they
        /// shared one, a user with a server-side agent selected got silence (task 9dce4c73).
        nonisolated enum Responder: String, Decodable, Sendable {
            /// Apple Intelligence answers here — private, fast, and the reason it exists.
            case onDevice
            /// Hers to answer, but not on this device. The server is asked instead.
            case server
            /// Not hers, or only mentions with nothing to answer.
            case nobody
        }

        let responder: Responder
        /// The message without its mention markup. Empty for `nobody`.
        let prompt: String
    }

    /// What this device can do about answering as Astrid. A message is sent with it, and the core
    /// decides from it, once, whether the server or this device answers.
    nonisolated struct Device: Encodable, Equatable, Sendable {
        /// The person chose the on-device model as their assistant.
        let onDeviceChosen: Bool
        /// The on-device model can run here.
        let onDeviceAvailable: Bool

        /// This device now. Read without waiting: a message is on its way out with it.
        @MainActor static var current: Device {
            now(chat: .shared, onDeviceAvailable: AppleFoundationModelService.shared.isAvailable)
        }

        /// "I run it" outranks the on-device model: the person's computer answers, so this device
        /// must not (ADEV-1286). The question still goes to the server, which calls no provider
        /// then, and answers after all if the person has since switched back on another device.
        /// The organization's service outranks it too (ADEV-1388).
        @MainActor static func now(chat: ChatService, onDeviceAvailable: Bool) -> Device {
            Device(onDeviceChosen: chat.isOnDeviceAstridChosen && !chat.isOwnComputerChosen
                       && !chat.isServiceAnswering,
                   onDeviceAvailable: onDeviceAvailable)
        }
    }

    /// After a message is sent: answer it here when this device is the one to, and post the reply
    /// through ChatService (the canonical entry point for anything that writes to a channel).
    ///
    /// Who answers is what the core decided as it sent the message, and is not asked again: the
    /// decision reads who is in the list and what was said last, from accounts only the core holds
    /// (ADEV-1562). When the server is to answer, the core has already queued the question with the
    /// message (ADEV-1303) and there is nothing to do.
    ///
    /// An answer made here is posted now or not at all: offline, or with the app closed first, it
    /// is lost. It was made from the tasks as they were, and hours later it would answer a
    /// conversation that has moved on, which is why the core's `postAgentResponse` is online only.
    @MainActor
    static func answerIfChosen(
        channelId: String, sent: ChatService.Sent, chat: ChatService = .shared,
        generate: (String) async -> String? = { await AppleFoundationModelService.shared.processChatMessage($0) }
    ) async {
        guard let reply = sent.astridReply, reply.responder == .onDevice else { return }
        guard let response = await generate(reply.prompt) else {
            logger.error("On-device processing returned no response")
            await askServerInstead(channelId: channelId, prompt: reply.prompt, messageId: sent.message.id, chat: chat)
            return
        }
        do {
            try await chat.postAgentResponse(channelId: channelId, content: response)
            logger.notice("On-device response posted to channel")
        } catch {
            logger.error("Failed to post on-device response: \(error.localizedDescription, privacy: .public)")
            chat.stopWaiting(channelId: channelId)
            // The server refuses an answer from here once "I run it" is chosen (409), which
            // another device may have done since this one last heard.
            await chat.refreshAssistantChoice(force: true)
        }
    }

    /// The model was chosen and ready, and gave no answer: the server is asked after all.
    @MainActor
    private static func askServerInstead(channelId: String, prompt: String, messageId: String,
                                         chat: ChatService) async {
        do {
            try await chat.requestServerAstridResponse(
                channelId: channelId, messageId: messageId, content: prompt)
            logger.notice("Astrid handed off to the server")
        } catch {
            chat.stopWaiting(channelId: channelId)
            logger.info("Server Astrid handoff unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }
}
