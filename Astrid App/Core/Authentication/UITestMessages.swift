//  UITestMessages.swift
//  A conversation in My Tasks' Messages for the UI tests (ADEV-1576). A fresh run has none, and
//  nothing arrives late on demand. With `-uiTestMessages=<seconds>` the run's own scratch cache holds
//  one taller than any screen, older history to load, and something that changes its height that many
//  seconds after it is asked for: the newest message's picture on iPhone and iPad; on the Mac, which
//  draws no pictures here, the line that says Astrid is answering. Debug only.

#if DEBUG
import AstridCore
import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum UITestMessages {
    /// One token, `-uiTestMessages=8`: a bare value keeps the Mac app from opening a window
    /// (`MacUITestArgs`).
    nonisolated static let argument = "-uiTestMessages"
    nonisolated static let channelId = "ui-test-messages"
    nonisolated static let pictureId = "ui-test-late-picture"
    nonisolated static let newest = "The newest message"

    /// How late the late part is, only under the UI-test flag.
    nonisolated static func delay(arguments: [String]) -> Double? {
        guard UITestSession.isUITesting(arguments: arguments) else { return nil }
        return arguments.first { $0.hasPrefix(argument + "=") }
            .flatMap { Double($0.dropFirst(argument.count + 1)) }
    }

    nonisolated static let delay = delay(arguments: ProcessInfo.processInfo.arguments)

    private static var isSeeded = false

    /// Called as a conversation is opened, so the channel is the person's own whoever this run is.
    static func seedOnce(virtualKey: String) async {
        guard let delay, !isSeeded, virtualKey.hasPrefix("virtual-chat:") else { return }
        isSeeded = true
        await seed(messages(from: 1, to: 30, "Message") + [newestMessage], channel: virtualKey)
        ChatService.shared.hasMore[channelId] = true
        #if os(macOS)
        _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(delay))
            ChatService.shared.typingAgent[channelId] = Brand.appName
        }
        #endif
    }

    /// The page before the first message. False when this is not the stand-in conversation.
    static func loadEarlier(channelId: String) async -> Bool {
        guard delay != nil, channelId == Self.channelId else { return false }
        await seed(messages(from: -9, to: 0, "Earlier"), channel: nil)
        ChatService.shared.hasMore[channelId] = false
        return true
    }

    /// The late picture, once it is due; nil for any other file.
    nonisolated static func picture(for fileId: String) async -> Data? {
        guard let delay, fileId == pictureId else { return nil }
        try? await _Concurrency.Task.sleep(for: .seconds(delay))
        #if canImport(UIKit)
        return UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        #else
        return nil
        #endif
    }

    private static var newestMessage: ChatMessage {
        var message = message(31, newest)
        #if canImport(UIKit)
        message.secureFiles = [SecureFile(id: pictureId, name: "late.png", size: 1, mimeType: "image/png")]
        #endif
        return message
    }

    private static func messages(from first: Int, to last: Int, _ name: String) -> [ChatMessage] {
        (first...last).map { message($0, "\(name) \($0 < 1 ? $0 + 10 : $0)") }
    }

    private static let start = Date().addingTimeInterval(-3600)

    private static func message(_ number: Int, _ content: String) -> ChatMessage {
        ChatMessage(id: "ui-test-message-\(number)", channelId: channelId, authorId: "ui-test-ann",
                    author: User(id: "ui-test-ann", email: nil, name: "Ann"), content: content, type: .TEXT,
                    createdAt: start.addingTimeInterval(Double(number) * 10))
    }

    private static func seed(_ messages: [ChatMessage], channel virtualKey: String?) async {
        var command = CoreCommand(kind: "seedCache")
        if let virtualKey { command.set("channels", [["id": channelId, "virtualKey": virtualKey]]) }
        command.set("messages", messages)
        struct Seeded: Decodable { let seeded: Bool }
        do {
            _ = try await AppCore.shared.session.run(command, as: Seeded.self)
        } catch {
            AppLog.debug("❌ [UITestMessages] could not seed: \(error)")
        }
    }
}
#endif
