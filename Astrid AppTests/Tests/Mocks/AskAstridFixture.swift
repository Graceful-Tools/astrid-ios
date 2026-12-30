//  AskAstridFixture.swift
//  Conversations in a throwaway astrid-core, for who answers a message (ADEV-1562).
//
//  c7 is My Tasks. c1 is a list only the person and an agent are in. c2 is a list with Ann in it,
//  where Astrid asked something last, and c3 is one where Ann spoke last. The list members carry no
//  account, as cached ones may: only the core can say which are agents.

import AstridCore
import Foundation
@testable import Astrid_App

enum AskAstridFixture {

    static func core(at path: String = ":memory:") throws -> CoreSession {
        let session = try CoreSession(cachePath: path, baseURL: CoreSearchFixture.server,
                                      credentials: CoreSearchFixture.NoCredentials(), background: false)
        var seed = CoreCommand(kind: "seedCache")
        for (key, value) in try JSONDecoder().decode([String: JSONValue].self, from: Data(conversations.utf8)) {
            seed.set(key, value)
        }
        _ = try session.runBlocking(seed, as: JSONValue.self)
        return session
    }

    /// Who the core says answers `content`, sent in `channel` with what the device can do.
    @MainActor
    static func reply(to content: String, in channel: String, defaults: UserDefaults,
                      chosen: Bool = true, available: Bool = true) async throws -> OnDeviceAstrid.Reply? {
        let session = try core()
        return try await ChatService(core: { session }, defaults: defaults)
            .sendMessage(channelId: channel, content: content,
                         askAstrid: .init(onDeviceChosen: chosen, onDeviceAvailable: available)).astridReply
    }

    private static let conversations = """
    {
      "users": [
        { "id": "me", "name": "Me" },
        { "id": "ann", "name": "Ann" },
        { "id": "ai-agent-claude", "name": "Claude", "isAIAgent": true, "aiAgentType": "claude" },
        { "id": "ai-agent-astrid", "name": "Astrid", "isAIAgent": true, "aiAgentType": "astrid_agent" }
      ],
      "lists": [
        { "id": "l1", "name": "Health", "privacy": "PRIVATE", "ownerId": "me",
          "listMembers": [{ "userId": "ai-agent-claude", "role": "member" }] },
        { "id": "l2", "name": "Home", "privacy": "SHARED", "ownerId": "me",
          "listMembers": [{ "userId": "ann", "role": "member" }] },
        { "id": "l3", "name": "Trip", "privacy": "SHARED", "ownerId": "me",
          "listMembers": [{ "userId": "ann", "role": "member" }] }
      ],
      "channels": [
        { "id": "c1", "listId": "l1" }, { "id": "c2", "listId": "l2" }, { "id": "c3", "listId": "l3" },
        { "id": "c7", "virtualKey": "virtual-chat:me:my-tasks" }
      ],
      "messages": [
        { "id": "m1", "channelId": "c2", "authorId": "ai-agent-astrid", "type": "TEXT",
          "content": "Want me to add Plank to Home?", "createdAt": "2026-12-30T10:00:00.000Z" },
        { "id": "m2", "channelId": "c3", "authorId": "ann", "type": "TEXT",
          "content": "Shall we leave at noon?", "createdAt": "2026-12-30T10:00:00.000Z" }
      ]
    }
    """
}
