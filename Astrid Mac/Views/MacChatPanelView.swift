//  MacChatPanelView.swift
//  Astrid for Mac — per-list chat (E1, made real-time/paginated/offline-aware in Task 91f2626d).
//  Binds to ChatService.cachedMessages (kept live by the core's stream), paginates history, and
//  shows pending/failed sends. Send stays offline-first via the shared service.

#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One panel per list, as on iOS (`ChatPanelView`, ADEV-1271): kept across a switch it held the last
/// list's draft and reply, and a slow answer for that list could land on the new one.
struct MacChatPanelView: View {
    let source: MacChatSource

    var body: some View { MacListChatPanel(source: source).id(source) }
}

/// The panel of one source, for that source's whole life on screen.
private struct MacListChatPanel: View {
    let source: MacChatSource
    @AppStorage(MacScrollBars.defaultsKey) private var showScrollBars = false
    @StateObject private var chat = ChatService.shared
    @StateObject private var auth = AuthManager.shared
    @State private var channelId: String?
    @State private var text = ""
    @State private var profileTarget: MacProfileTarget?   // author name → profile (0994eabb)
    @State private var loadingMore = false
    @State private var members: [ListMember] = []
    @State private var suggestions: [MacAutocomplete.Suggestion] = []
    @State private var activeHit: MacAutocompleteHit?
    @State private var attaching = false
    @State private var replyingTo: ChatMessage?
    /// "… is thinking" indicator (eb1b7da6), from the core's live stream.
    private var agentTypingName: String? { channelId.flatMap { chat.typingAgent[$0] } }
    @State private var loadingChannel = false       // first-load spinner (1c3562e9)

    /// Live messages from the observable service cache (the core's live stream keeps it fresh).
    private var messages: [ChatMessage] {
        guard let cid = channelId else { return [] }
        return chat.cachedMessages[cid] ?? []
    }
    /// Task ids in chat link (AITD-439); `#N` means the list's board, when it is on one.
    private var identifierLinks: TaskIdentifiers.LinkContext {
        let listId: String? = if case .list(let id) = source { id } else { nil }
        return .forList(listId: listId, lists: ListService.shared.lists, projects: ProjectService.shared.projects)
    }
    private var hasMore: Bool { channelId.flatMap { chat.hasMore[$0] } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            // Loading + branded empty states (1c3562e9) via the tested surface rule (e4d0eb84).
            switch MacChatLoadState.surface(loading: loadingChannel, hasMessages: !messages.isEmpty) {
            case .spinner:
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(NSLocalizedString("mac.loading_messages", comment: "")).macFont(.caption).foregroundStyle(Theme.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty:
                MacEmptyState(copy: .chatEmpty)
            case .messages:
            ScrollViewReader { proxy in
                ScrollView {
                    if hasMore {
                        Button(action: loadEarlier) {
                            if loadingMore { ProgressView().controlSize(.small) }
                            else { Text(NSLocalizedString("chat.load_earlier", comment: "")).macFont(.callout) }
                        }
                        .buttonStyle(.borderless).padding(.vertical, 6)
                    }
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { m in row(m).id(m.id) }
                        if let name = agentTypingName {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(String(format: NSLocalizedString("mac.agent_thinking", comment: ""), name))
                                    .macFont(.caption).foregroundStyle(Theme.textMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        }
                    }
                    .padding()
                }
                .macScrollBars(showScrollBars)
                .onChange(of: messages.count) {
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            }
            Divider()
            VStack(spacing: 0) {
                if !suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(suggestions) { s in
                            Button { apply(s) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: s.icon).foregroundStyle(Theme.accent)
                                    Text(s.label).lineLimit(1); Spacer()
                                }
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .macHoverHighlight()
                            .macPointingHand()
                        }
                    }
                    .background(Theme.bgSecondary).clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 8).padding(.top, 6)
                }
                if let r = replyingTo {
                    HStack(spacing: 6) {
                        Image(systemName: "arrowshape.turn.up.left").foregroundStyle(Theme.accent).macFont(.caption)
                        Text(String(format: NSLocalizedString("mac.replying_to", comment: ""), r.author?.displayName ?? NSLocalizedString("mac.unknown_author", comment: ""), r.content))
                            .macFont(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        Spacer()
                        Button { replyingTo = nil } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.textMuted)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                }
                HStack {
                    Button { attachFile() } label: { Image(systemName: "paperclip") }
                        .buttonStyle(.borderless).disabled(channelId == nil || attaching)
                        .help(NSLocalizedString("mac.attach_file", comment: ""))
                    if attaching { ProgressView().controlSize(.small) }
                    TextField(NSLocalizedString("mac.message_placeholder", comment: ""), text: $text)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(send)
                        .onChange(of: text) { updateSuggestions() }
                    Button(NSLocalizedString("chat.send", comment: ""), action: send).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(8)
            }
        }
        // Behind the list's own tasks, which matter more (ADEV-1271).
        .task(priority: .utility) { await load() }
        .sheet(item: $profileTarget) { target in MacUserProfileView(userId: target.id) }

    }

    // MARK: autocomplete (@ mention / # list / ! task) — Task cc67a3a5

    private func updateSuggestions() {
        guard let hit = MacAutocomplete.detectTrigger(in: text) else { suggestions = []; activeHit = nil; return }
        activeHit = hit
        // Shared builder (same as task-detail comments) so both inputs behave identically. A list
        // chat stands for its list; My Tasks and friends for every list, as on iOS (ADEV-1046).
        let listId: String?
        if case .list(let id) = source { listId = id } else { listId = nil }
        suggestions = MacAutocomplete.suggestions(for: hit, task: nil, listId: listId, members: members,
                                                  lists: ListService.shared.lists, tasks: TaskService.shared.tasks,
                                                  agents: AIAgentCache.known,
                                                  me: AuthManager.shared.userId)
    }

    private func apply(_ s: MacAutocomplete.Suggestion) {
        guard let hit = activeHit else { return }
        text = MacAutocomplete.insert(label: s.label, id: s.id, into: text, hit: hit)
        suggestions = []; activeHit = nil
    }

    /// Attach a file to the channel: read off-main, persist locally + queue upload via the Outbox
    /// (offline-first, same context keys as iOS chat), then send a message referencing it.
    private func attachFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false; panel.canChooseFiles = true; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let cid = channelId else { return }
        let name = url.lastPathComponent
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        attaching = true
        _Concurrency.Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { await MainActor.run { attaching = false }; return }
            await MainActor.run {
                let fileId = AttachmentService.shared.saveLocallyAndUploadAsync(
                    fileData: data, fileName: name, mimeType: mime, context: ChatComposer.uploadContext(channelId: cid, listId: source.listIdForMembers))
                attaching = false
                AppActions.perform("Attach file") {
                    _ = try await chat.sendMessage(channelId: cid, content: name, fileId: fileId)
                }
            }
        }
    }

    private func isPending(_ m: ChatMessage) -> Bool { m.id.hasPrefix("temp_") }

    /// Others' messages: an agent's own mark, else the photo, else a badge or initials (AWTD2-67).
    @ViewBuilder private func chatAvatar(_ m: ChatMessage, isAgent: Bool) -> some View {
        Group {
            switch MacChatBubbleStyle.avatar(author: m.author, isAgent: isAgent) {
            case .brandMark(let asset):
                Image(asset).resizable().aspectRatio(contentMode: .fit)
            case .photo(let s):
                CachedAsyncImage(url: URL(string: s)) { img in
                    img.resizable().aspectRatio(contentMode: .fill)
                } placeholder: { chatAvatarPlaceholder(m, isAgent: isAgent) }
            case .agentBadge, .initials:
                chatAvatarPlaceholder(m, isAgent: isAgent)
            }
        }
        .frame(width: 22, height: 22)
        .clipShape(Circle())
        // The photo opens the profile, like the name beside it. An agent has none (0994eabb).
        .macOpensProfile(MacProfileLink.userId(authorId: m.authorId, isAgent: isAgent),
                         target: $profileTarget)
    }

    private func chatAvatarPlaceholder(_ m: ChatMessage, isAgent: Bool) -> some View {
        ZStack {
            Circle().fill(isAgent ? Theme.palette.agent : Theme.accent)
            if isAgent {
                Image(systemName: "sparkles").macFont(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            } else {
                Text(m.author?.initials ?? "?").macFont(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
            }
        }
    }

    /// Web/iOS-style bubble row (eb1b7da6): mine right-aligned in accent, agents purple with a
    /// sparkles badge + avatar, others left with an initials avatar; markdown and @/#/! references
    /// both drawn by the SHARED MacMarkdownText, the same renderer a comment uses (AITD-390).
    private func row(_ m: ChatMessage) -> some View {
        let mine = MacChatBubbleStyle.isMine(authorId: m.authorId, currentUserId: auth.userId)
        let agent = m.isFromAgent
        return HStack(alignment: .bottom, spacing: 8) {
            if mine { Spacer(minLength: 40) }
            if MacChatBubbleStyle.showsAvatar(isMine: mine) { chatAvatar(m, isAgent: agent) }
            VStack(alignment: MacChatBubbleStyle.alignment(isMine: mine), spacing: 2) {
                HStack(spacing: 4) {
                    if !mine {
                        let who = MacAuthorDisplay.of(authorId: m.authorId, author: m.author,
                                                      currentUser: AuthManager.shared.currentUser)
                        Text(who.name).macFont(.caption).bold().foregroundStyle(Theme.textSecondary)
                            .macOpensProfile(MacProfileLink.userId(authorId: m.authorId, isAgent: agent),
                                             target: $profileTarget)
                        if agent {
                            Image(systemName: "sparkles").macFont(.caption2).foregroundStyle(Theme.palette.agentInk)
                        }
                    }
                    if let d = m.createdAt { Text(d, style: .relative).macFont(.caption2).foregroundStyle(Theme.textMuted) }
                    if isPending(m) {
                        Label(NSLocalizedString("mac.sending", comment: ""), systemImage: "clock").labelStyle(.titleOnly)
                            .macFont(.caption2).foregroundStyle(Theme.textMuted)
                    }
                }
                // One composed renderer for both Mac bubbles (AITD-390): blocks from the shared
                // parser, inline marks and references from the shared extension. A message is
                // markdown on web and in a comment, so it is markdown here too — and a
                // single-paragraph message, which is nearly all of them, parses to one block and
                // draws exactly as it did. `fillsWidth: false` is the bubble's hug-your-text mode.
                MacMarkdownText(source: m.content, fillsWidth: false)
                    .environment(\.taskIdentifierLinks, identifierLinks)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(MacChatBubbleStyle.fill(isMine: mine, isAgent: agent))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .opacity(isPending(m) ? 0.6 : 1)
            }
            if !mine { Spacer(minLength: 40) }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .contentShape(Rectangle())
        .macHoverHighlight()   // hover affordance surfaces the context-menu interactivity (77225941)
        .contextMenu {
            Button(NSLocalizedString("actions.copy", comment: "")) {
                PlatformPasteboard.copy(m.content)
            }
            Button(NSLocalizedString("mac.reply", comment: "")) { replyingTo = m }
            if MacChatActions.canDelete(authorId: m.authorId, currentUserId: auth.userId, isPending: isPending(m)) {
                Divider()
                Button(NSLocalizedString("actions.delete", comment: ""), role: .destructive) { deleteMessage(m) }
            }
        }
    }

    private func deleteMessage(_ m: ChatMessage) {
        guard let cid = channelId else { return }
        AppActions.perform("Delete message") { try await chat.deleteMessage(id: m.id, channelId: cid) }
    }

    private func load() async {
        loadingChannel = true
        switch source {
        case .list(let id):
            channelId = try? await chat.resolveChannel(forListId: id)
        case .virtual(let key):
            // My Tasks and friends: same channel iOS and web resolve.
            channelId = try? await chat.resolveVirtualChannel(virtualKey: key)
        }
        if let cid = channelId {
            _ = try? await chat.fetchMessages(channelId: cid)   // populates the observable cache
        }
        // Spinner clears DETERMINISTICALLY here (e4d0eb84) — it waits on nothing live.
        loadingChannel = false
        _Concurrency.Task { await chat.refreshAssistantChoice() }
        // Who can be @mentioned comes last: the messages never wait for it. A virtual list has none.
        guard let id = source.listIdForMembers else { return }
        try? await ListMemberService.shared.fetchMembers(listId: id)
        members = ListMemberService.shared.membersByList[id] ?? []
    }

    private func loadEarlier() {
        guard let cid = channelId, !loadingMore else { return }
        loadingMore = true
        AppActions.perform("Load messages") {
            defer { loadingMore = false }
            try await chat.loadMoreMessages(channelId: cid)
        }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let cid = channelId else { return }
        // Optimistic/offline-first: the temp message appears immediately; keep the draft until it's accepted.
        let replyId = replyingTo?.id
        // Taken once: the send and the answer after it must agree on who answers.
        let device = OnDeviceAstrid.Device.current
        AppActions.perform("Send message") {
            let sent = try await chat.sendMessage(channelId: cid, content: t, replyToId: replyId,
                                                  askAstrid: device)
            text = ""
            replyingTo = nil
            // Apple Intelligence parity with iOS: when the on-device model is the chosen agent,
            // Astrid answers locally. Mac never did this, so @Astrid did nothing here (8dded037).
            // When it is NOT the chosen agent, the server answers instead (9dce4c73).
            await OnDeviceAstrid.answerIfChosen(channelId: cid, content: t,
                                                listId: source.listIdForMembers,
                                                messageId: sent.id, device: device)
            await chat.refreshAssistantChoice()
        }
    }
}
#endif
