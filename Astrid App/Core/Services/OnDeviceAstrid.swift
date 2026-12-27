//  OnDeviceAstrid.swift
//  Asking Astrid to answer a chat message, on device or through the server — shared by iOS and Mac.
//
//  This lived inline in iOS's ChatInputView, so the Mac chat never triggered it: with Apple
//  Foundation Models chosen as the default agent, @mentioning Astrid on Mac did nothing at all
//  (task 8dded037). Whether a message is hers, who answers it and what they are asked is
//  astrid-core's rule (`astrid_rules::astrid_reply`, ADEV-1292), shared with every client; this
//  file only acts on the answer.
import AstridCore
import Foundation
import os.log

private let logger = Logger(subsystem: Brand.logSubsystem, category: "OnDeviceAstrid")

enum OnDeviceAstrid {

    /// Who answers a message, and what they are asked.
    struct Reply: Decodable, Equatable {
        /// "We cannot answer here" and "there is nothing to answer" are separate cases: when they
        /// shared one, a user with a server-side agent selected got silence (task 9dce4c73).
        enum Responder: String, Decodable {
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

    private struct Request: Encodable {
        let kind = "astridReply"
        let content: String
        let listId: String?
        let onDeviceChosen: Bool
        let onDeviceAvailable: Bool
    }

    static func reply(to content: String, listId: String?,
                      onDeviceChosen: Bool, onDeviceAvailable: Bool) -> Reply {
        do {
            return try CoreRules.ask(Request(content: content, listId: listId,
                                             onDeviceChosen: onDeviceChosen,
                                             onDeviceAvailable: onDeviceAvailable), as: Reply.self)
        } catch {
            // The core answers every well-formed request, and this one always is.
            logger.error("astrid-core refused astridReply: \(error.localizedDescription, privacy: .public)")
            return Reply(responder: .nobody, prompt: "")
        }
    }

    /// Full flow: decide, generate on device, and post the reply through ChatService (the canonical
    /// entry point for anything that writes to a channel). Silent when it does not apply.
    @MainActor
    static func respondIfNeeded(channelId: String, content: String, listId: String?,
                                messageId: String? = nil) async {
        // A failed settings fetch is not "she is not selected" — we simply do not know, and the
        // server does, so let it decide rather than going quiet on a network blip.
        let onDeviceChosen = (try? await ChatService.shared.getAIAssistantSettings())?.isOnDeviceModel ?? false

        let reply = Self.reply(to: content, listId: listId, onDeviceChosen: onDeviceChosen,
                               onDeviceAvailable:AppleFoundationModelService.shared.isAvailable)
        switch reply.responder {
        case .nobody:
            return
        case .server:
            await handOffToServer(channelId: channelId, prompt: reply.prompt, messageId: messageId)
        case .onDevice:
            await answerOnDevice(channelId: channelId, prompt: reply.prompt)
        }
    }

    @MainActor
    private static func answerOnDevice(channelId: String, prompt: String) async {
        guard let response = await AppleFoundationModelService.shared.processChatMessage(prompt) else {
            logger.error("On-device processing returned no response")
            return
        }
        do {
            try await ChatService.shared.postAgentResponse(channelId: channelId, content: response)
            logger.notice("On-device response posted to channel")
        } catch {
            logger.error("Failed to post on-device response: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Ask the server to answer as Astrid, because this device cannot.
    ///
    /// Failure is deliberately quiet. Until the server ships its half (web task f0700542) this
    /// call 404s, and the user sees exactly the silence they already saw — so the client half is
    /// safe to ship first, and starts working on its own once the server deploys.
    @MainActor
    private static func handOffToServer(channelId: String, prompt: String, messageId: String?) async {
        do {
            try await ChatService.shared.requestServerAstridResponse(
                channelId: channelId, messageId: messageId, content: prompt)
            logger.notice("Astrid handed off to the server")
        } catch {
            logger.info("Server Astrid handoff unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }
}
