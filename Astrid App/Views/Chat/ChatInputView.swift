import SwiftUI
import os.log

private let logger = Logger(subsystem: Brand.logSubsystem, category: "ChatInput")

/// Chat message input — wraps RichTextInput with chat-specific send logic
struct ChatInputView: View {
    @ThemedPalette private var palette

    let channelId: String
    let listId: String?
    var availableAgents: [User] = []
    var replyingTo: ChatMessage?
    var onCancelReply: (() -> Void)?

    private var uploadContext: [String: String] {
        ChatComposer.uploadContext(channelId: channelId, listId: listId)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Reply-to banner
            if let replyingTo = replyingTo {
                HStack {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.accent)
                    Text(String(format: NSLocalizedString("comments.replying_to", comment: "Replying to %@"),
                                replyingTo.author?.displayName ?? NSLocalizedString("mac.unknown_author", comment: "Unknown")))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textMuted)
                    Spacer()
                    Button { onCancelReply?() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(palette.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Theme.spacing20)
                .padding(.bottom, Theme.spacing4)
            }

            // Shared rich text input with autocomplete + attachments + colored references
            RichTextInput(
                placeholder: NSLocalizedString("chat.message_placeholder", comment: "Message..."),
                listId: listId,
                availableAgents: availableAgents,
                uploadContext: uploadContext,
                onSend: { content, type, fileIds in
                    sendChatMessage(content: content, type: type, fileIds: fileIds)
                }
            )
        }
        .task { await ChatService.shared.refreshAssistantChoice() }
    }

    private func sendChatMessage(content: String, type: Comment.CommentType, fileIds: [String]) {
        let currentUserId = AuthManager.shared.userId

        // A chat message carries one file, so several attachments become several messages —
        // the same rule comments use, via the same tested split. Text rides the first.
        let drafts = CommentAttachmentBatch.drafts(text: content,
                                                   fileIds: fileIds,
                                                   useMarkdown: type != .TEXT)
        guard !drafts.isEmpty else { return }

        // Taken once, for every message of this send.
        let device = OnDeviceAstrid.Device.current
        _Concurrency.Task {
            // Sent one at a time so they land in the order they were picked. Each is caught
            // on its own: one failure must not abandon the attachments behind it.
            // The text rides the FIRST draft, so that is the message Astrid may be the one to
            // answer, and the id the server dedupes a handoff on.
            var first: ChatService.Sent?
            for draft in drafts {
                do {
                    let sent = try await ChatService.shared.sendMessage(
                        channelId: channelId,
                        content: draft.content,
                        type: draft.type,
                        fileId: draft.fileId,
                        replyToId: replyingTo?.id,
                        authorId: currentUserId,
                        askAstrid: device
                    )
                    if first == nil { first = sent }
                } catch {
                    logger.error("Failed to send chat message: \(error.localizedDescription, privacy: .public)")
                }
            }
            await MainActor.run { onCancelReply?() }

            // Shared with the Mac: it used to be inline here, which is why the Mac chat never
            // answered at all (task 8dded037).
            if let first { await OnDeviceAstrid.answerIfChosen(channelId: channelId, sent: first) }
            await ChatService.shared.refreshAssistantChoice()
        }
    }
}
