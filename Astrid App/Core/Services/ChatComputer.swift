//  ChatComputer.swift
//  "I run it" for Messages: the person's own computer answers instead of Astrid's server (ADEV-1286).
//
//  The server holds the choice and the state of each message (astrid-web `docs/API_CONTRACT.md`,
//  "Messages answered by the sender's own computer"); astrid-core reads them (`chatComputer`).

import AstridCore
import Foundation

/// What the person's own computer is doing with their messages, as the core answers it.
nonisolated struct ChatComputerStatus: Decodable, Equatable, Sendable {
    struct Computer: Decodable, Equatable, Sendable {
        let online: Bool
        /// Nil until one has checked in.
        let lastSeenAt: String?
        let name: String?
        /// The agent it answers with (`MessagesAgent.harness`). Nil until it has said one (ADEV-1763).
        var harness: String?
    }

    enum State: String, Decodable, Sendable { case waiting, working, offline }

    /// The conversation's one open message to draw: the one being worked on, else the oldest.
    struct Open: Decodable, Equatable, Sendable {
        let state: State
        let agentName: String?
    }

    /// The person chose "I run it".
    let enabled: Bool
    /// `service` when the server's organization runs the assistant for everyone (ADEV-1388).
    var answeredBy: String?
    let computer: Computer
    let status: Open?

    /// How the server says so, here and with the agent modes.
    static let service = "service"
    var isAnsweredByService: Bool { answeredBy == Self.service }

    /// `channelId` nil asks about the computer alone, for the settings row.
    static func command(channelId: String?) -> CoreCommand {
        var command = CoreCommand(kind: "chatComputer")
        command.set("channelId", channelId)
        return command
    }
}

/// The one line under a conversation while an answer is on its way.
nonisolated enum ChatStatusLine: Equatable, Sendable {
    case working(agent: String)
    case waitingForComputer
    case computerOffline
    /// The organization's service answers here, so no computer is named (ADEV-1388).
    case waitingForService
    case serviceOffline

    /// The saved state of the person's own message is the better answer; typing events only pass by.
    init?(computer: ChatComputerStatus.Open?, byService: Bool = false, typingAgent: String?) {
        switch computer?.state {
        case .working: self = .working(agent: computer?.agentName ?? Brand.appName)
        case .waiting: self = byService ? .waitingForService : .waitingForComputer
        case .offline: self = byService ? .serviceOffline : .computerOffline
        case nil:
            guard let typingAgent else { return nil }
            self = .working(agent: typingAgent)
        }
    }

    var text: String {
        switch self {
        case .working(let agent):
            return String(format: NSLocalizedString("chat.agent_working", comment: ""), agent)
        case .waitingForComputer: return NSLocalizedString("chat.computer.waiting", comment: "")
        case .computerOffline: return NSLocalizedString("chat.computer.offline", comment: "")
        case .waitingForService:
            return String(format: NSLocalizedString("chat.messages_service.waiting", comment: ""), Brand.appName)
        case .serviceOffline:
            return String(format: NSLocalizedString("chat.messages_service.offline", comment: ""), Brand.appName)
        }
    }

    var isWorking: Bool {
        if case .working = self { return true }
        return false
    }
}
