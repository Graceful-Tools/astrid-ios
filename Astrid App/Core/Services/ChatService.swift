import AstridCore
import Combine
import Foundation

/// A list's chat — through astrid-core.
///
/// The core holds the channels and each channel's messages in its cache, journals every send (a
/// picture's upload first, the message waiting for it), and keeps the transcript current from the
/// live stream (docs/CORE_MIGRATION.md). This service keeps the per-channel buckets the chat
/// panels bind to and reads them back when the core says a channel moved.
@MainActor
class ChatService: ObservableObject {
    static let shared = ChatService()

    @Published var isLoading = false
    @Published var errorMessage: String?
    /// Chat sends waiting to reach the server.
    @Published var pendingOperationsCount: Int = 0
    /// channelId → its messages, oldest first.
    @Published var cachedMessages: [String: [ChatMessage]] = [:]
    /// listId (or virtual key) → channelId.
    @Published var channelForList: [String: String] = [:]
    /// channelId → whether there is older history on the server.
    @Published var hasMore: [String: Bool] = [:]
    /// channelId → the agent writing a reply there right now.
    @Published var typingAgent: [String: String] = [:]
    /// channelId → where the person's open message there is, when their own computer answers it.
    @Published private(set) var computerStatus: [String: ChatComputerStatus.Open] = [:]

    private var core: CoreSession { coreSource() }
    private let coreSource: () -> CoreSession
    private let defaults: UserDefaults
    /// When each channel was last asked of the server, so reopening a panel does not fetch twice.
    private var lastFetchTime: [String: Date] = [:]

    private let computerSource: ((String) async throws -> ChatComputerStatus)?
    private let isOnline: @MainActor () -> Bool
    private let quietAfter: Duration
    /// Channels a panel is showing, once for each panel.
    private var openChannels: [String] = []
    /// Channels whose "waiting" line is this device's own, drawn before the server has said.
    private var expectingComputer: Set<String> = []
    private var quietTimers: [String: _Concurrency.Task<Void, Never>] = [:]
    /// The newest read of each channel's state; an older answer would bring an answered message back.
    private var computerReads: [String: Int] = [:]

    /// - Parameter quietAfter: how long "working" stays after its last start (API contract: 45 s).
    init(core: @escaping () -> CoreSession = { AppCore.shared.session }, defaults: UserDefaults = .standard,
         computer: ((String) async throws -> ChatComputerStatus)? = nil,
         isOnline: @escaping @MainActor () -> Bool = { NetworkMonitor.shared.isConnected },
         quietAfter: Duration = .seconds(45)) {
        coreSource = core
        self.defaults = defaults
        computerSource = computer
        self.isOnline = isOnline
        self.quietAfter = quietAfter
    }

    // MARK: - Channels

    /// The chat channel for a list — the cache's, else the server's, which creates it on first use.
    func resolveChannel(forListId listId: String) async throws -> String {
        try await resolve(key: listId, CoreCommand(kind: "resolveChatChannel", ["listId": .value(listId)]))
    }

    /// The chat channel of a virtual list, such as My Tasks.
    func resolveVirtualChannel(virtualKey: String) async throws -> String {
        try await resolve(key: virtualKey,
                          CoreCommand(kind: "resolveChatChannel", ["virtualKey": .value(virtualKey)]))
    }

    private func resolve(key: String, _ command: CoreCommand) async throws -> String {
        if let channelId = channelForList[key] { return channelId }
        #if DEBUG
        await UITestMessages.seedOnce(virtualKey: key)
        #endif
        let channel = try await core.run(command, as: ChatChannel.self)
        channelForList[key] = channel.id
        return channel.id
    }

    // MARK: - Reading

    /// A channel's messages: the cache at once, then the server's newest page — refreshed in the
    /// background when the cache has some, awaited when it has none.
    func fetchMessages(channelId: String, useCache: Bool = true) async throws -> [ChatMessage] {
        let cached = await read(channelId: channelId)
        if useCache, !cached.isEmpty {
            backgroundRefresh(channelId: channelId)
            return cached
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            return try await refreshMessagesFromServer(channelId: channelId)
        } catch {
            // Offline: the cache is the answer.
            errorMessage = error.localizedDescription
            return cached
        }
    }

    /// Fetch the newest page now and answer with the channel as the cache then holds it — the
    /// fallback poll and explicit refreshes.
    @discardableResult
    func refreshMessagesFromServer(channelId: String) async throws -> [ChatMessage] {
        lastFetchTime[channelId] = Date()
        let page = try await core.run(
            CoreCommand(kind: "loadChatMessages", ["channelId": .value(channelId)]), as: Page.self)
        hasMore[channelId] = page.hasMore
        publish(page.messages, in: channelId)
        return page.messages
    }

    /// The page before the oldest message this device holds.
    func loadMoreMessages(channelId: String) async throws {
        guard hasMore[channelId] == true,
              let oldest = cachedMessages[channelId]?.first(where: { !$0.isPending })?.createdAt
        else { return }
        #if DEBUG
        if await UITestMessages.loadEarlier(channelId: channelId) {
            await read(channelId: channelId)
            return
        }
        #endif
        let page = try await core.run(
            CoreCommand(kind: "loadChatMessages", [
                "channelId": .value(channelId),
                "before": .value(WireDate.string(from: oldest)),
            ]),
            as: Page.self)
        hasMore[channelId] = page.hasMore
        publish(page.messages, in: channelId)
    }

    private struct Page: Decodable {
        let messages: [ChatMessage]
        let hasMore: Bool
    }

    /// What the core holds for `channelId`, published into its bucket.
    @discardableResult
    private func read(channelId: String) async -> [ChatMessage] {
        guard let messages = try? await core.run(
            CoreCommand(kind: "chatMessages", ["channelId": .value(channelId)]), as: [ChatMessage].self)
        else { return cachedMessages[channelId] ?? [] }
        publish(messages, in: channelId)
        return messages
    }

    private func publish(_ messages: [ChatMessage], in channelId: String) {
        guard cachedMessages[channelId] != messages else { return }
        cachedMessages[channelId] = messages
        // A reply from an agent is the end of its typing, whatever the stream said.
        if messages.last?.isFromAgent == true {
            let hadComputer = computerStatus[channelId] != nil
            stopWaiting(channelId: channelId)
            // Another message may still be open.
            if hadComputer { _Concurrency.Task { await self.refreshComputer(channelId: channelId) } }
        }
        NotificationCenter.default.post(name: .chatMessageDidSync, object: nil, userInfo: ["channelId": channelId])
    }

    /// Ask the server again, at most every 30 seconds per channel.
    private func backgroundRefresh(channelId: String) {
        if let last = lastFetchTime[channelId], Date().timeIntervalSince(last) < 30 { return }
        lastFetchTime[channelId] = Date()
        _Concurrency.Task { try? await self.refreshMessagesFromServer(channelId: channelId) }
    }

    /// The core says a channel moved — the live stream, a delivery, a pass: read back the ones a
    /// panel is showing.
    func coreDidChange(_ change: CoreChange) {
        switch change {
        case .chat(let channelId) where cachedMessages[channelId] != nil:
            _Concurrency.Task { await self.read(channelId: channelId) }
        case .agentTyping(let channelId?, _, let agentName, let active):
            if active {
                // Somebody is answering, so this device's guess that it waits is over.
                if expectingComputer.remove(channelId) != nil { computerStatus[channelId] = nil }
                typingAgent[channelId] = agentName ?? Brand.appName
                hideWhenQuiet(channelId: channelId)
            } else {
                typingAgent[channelId] = nil
            }
        case .chatComputer(let channelId) where openChannels.contains(channelId):
            _Concurrency.Task { await self.refreshComputer(channelId: channelId) }
        case .delivered(let delivery) where !delivery.undescribed:
            // The channels a delivery touched, of those a panel is showing (AITD-454).
            for channelId in delivery.channelIds where cachedMessages[channelId] != nil {
                _Concurrency.Task { await self.read(channelId: channelId) }
            }
            refreshOpenComputers()
        case .synced, .unknown, .delivered:
            for channelId in cachedMessages.keys {
                _Concurrency.Task { await self.read(channelId: channelId) }
            }
            refreshOpenComputers()
            refreshOutboxCounts()
        default:
            break
        }
    }

    // MARK: - An answer on its way (ADEV-1286)

    /// The one line under a conversation, on every platform.
    func statusLine(channelId: String?) -> ChatStatusLine? {
        guard let channelId else { return nil }
        return ChatStatusLine(computer: computerStatus[channelId], byService: isServiceAnswering,
                              typingAgent: typingAgent[channelId])
    }

    /// Keep a conversation's state current while it is on screen. Runs until it is cancelled.
    ///
    /// A computer going offline and a claim running out come from the clock and have no event, so
    /// an open message is read again every 20 seconds (API contract).
    func watchComputer(channelId: String) async {
        openChannels.append(channelId)
        defer { openChannels.firstIndex(of: channelId).map { _ = openChannels.remove(at: $0) } }
        if answersHaveState { await refreshComputer(channelId: channelId) }
        while !_Concurrency.Task.isCancelled {
            try? await _Concurrency.Task.sleep(for: .seconds(20))
            guard !_Concurrency.Task.isCancelled else { return }
            if computerStatus[channelId] != nil { await refreshComputer(channelId: channelId) }
        }
    }

    /// Ask the server where the person's open message is. A failed read keeps the last answer.
    func refreshComputer(channelId: String) async {
        let read = (computerReads[channelId] ?? 0) + 1
        computerReads[channelId] = read
        guard let answer = try? await readComputer(channelId: channelId),
              computerReads[channelId] == read else { return }
        // Nothing open yet, and this device has just sent something: the server has still to hear
        // of it. The line it drew stays until the server knows, somebody answers, or it runs out.
        if answer.enabled || answer.isAnsweredByService, answer.status == nil,
           expectingComputer.contains(channelId) { return }
        expectingComputer.remove(channelId)
        if computerStatus[channelId] != answer.status { computerStatus[channelId] = answer.status }
    }

    private func readComputer(channelId: String) async throws -> ChatComputerStatus {
        if let computerSource { return try await computerSource(channelId) }
        return try await core.run(ChatComputerStatus.command(channelId: channelId), as: ChatComputerStatus.self)
    }

    /// The conversations on screen, when the server keeps a state for them. Nobody else has one.
    private func refreshOpenComputers() {
        guard answersHaveState else { return }
        for channelId in Set(openChannels) {
            _Concurrency.Task { await self.refreshComputer(channelId: channelId) }
        }
    }

    /// The live stream is back: whatever moved meanwhile told no one.
    func streamDidReconnect() { refreshOpenComputers() }

    /// The server no longer has everything this device missed (ADEV-1676): fetch the conversations
    /// on screen now, and any other when it is next opened, however recently it was asked for.
    func rereadFromServer() {
        lastFetchTime = [:]
        for channelId in Set(openChannels) {
            _Concurrency.Task { _ = try? await self.refreshMessagesFromServer(channelId: channelId) }
        }
    }

    /// The live stream dropped: nobody will say a reply finished while nothing is listening.
    func streamDidDrop() { typingAgent = [:] }

    /// A message Astrid will answer was just sent: say so now, rather than when the server does.
    /// Not while offline, when nobody has it yet.
    private func expectAnswer(channelId: String) {
        guard isOnline() else { return }
        if !answersHaveState {
            typingAgent[channelId] = Brand.appName
        } else if computerStatus[channelId] == nil {
            expectingComputer.insert(channelId)
            computerStatus[channelId] = .init(state: .waiting, agentName: nil)
        }
        hideWhenQuiet(channelId: channelId)
    }

    /// Nothing more is coming: an answer, an error, or the message was taken back.
    func stopWaiting(channelId: String) {
        quietTimers.removeValue(forKey: channelId)?.cancel()
        typingAgent[channelId] = nil
        expectingComputer.remove(channelId)
        computerStatus[channelId] = nil
    }

    /// Take down what this device drew on its own word, or a start nobody renewed.
    private func hideWhenQuiet(channelId: String) {
        quietTimers[channelId]?.cancel()
        quietTimers[channelId] = _Concurrency.Task { [quietAfter] in
            try? await _Concurrency.Task.sleep(for: quietAfter)
            guard !_Concurrency.Task.isCancelled else { return }
            self.quietTimers[channelId] = nil
            self.typingAgent[channelId] = nil
            if self.expectingComputer.remove(channelId) != nil { self.computerStatus[channelId] = nil }
        }
    }

    // MARK: - Writing

    /// A message just sent and, when it was sent with `askAstrid`, who the core said answers it.
    nonisolated struct Sent: Decodable, Sendable {
        let message: ChatMessage
        let astridReply: OnDeviceAstrid.Reply?

        private enum CodingKeys: String, CodingKey { case astridReply }

        /// The core answers with the message itself, the decision one more field of it.
        init(from decoder: Decoder) throws {
            message = try ChatMessage(from: decoder)
            astridReply = try decoder.container(keyedBy: CodingKeys.self)
                .decodeIfPresent(OnDeviceAstrid.Reply.self, forKey: .astridReply)
        }
    }

    /// Send a message — at once in the transcript, to the server when it can.
    ///
    /// - Parameter fileId: a file to carry. A temporary one is a file the person just picked,
    ///   staged by `AttachmentService`: the core copies it, uploads it, and sends the message once
    ///   the upload answers, all through its journal.
    /// - Parameter askAstrid: what this device can do about answering as Astrid. The core then
    ///   queues the question for the server with the message, when the server is the one to answer,
    ///   so it outlives the app being closed (ADEV-1303), and says who answers in what this
    ///   returns, for `OnDeviceAstrid.answerIfChosen`. Nil asks nobody.
    func sendMessage(
        channelId: String,
        content: String,
        type: Comment.CommentType = .TEXT,
        fileId: String? = nil,
        replyToId: String? = nil,
        authorId: String? = nil,
        askAstrid: OnDeviceAstrid.Device? = nil
    ) async throws -> Sent {
        var command = CoreCommand(kind: "sendChatMessage", [
            "channelId": .value(channelId), "content": .value(content), "type": .value(type.rawValue),
        ])
        command.set("askAstrid", askAstrid)
        command.set("replyToId", replyToId)
        command.set("fileId", fileId)
        if let fileId, fileId.hasPrefix("temp_"),
           let staged = AttachmentService.shared.pendingUploads[fileId] {
            command.set("path", staged.localPath)
            command.set("name", staged.fileName)
            command.set("mimeType", staged.mimeType)
        }
        let sent = try await core.run(command, as: Sent.self)
        var bucket = cachedMessages[channelId] ?? []
        bucket.removeAll { $0.id == sent.message.id }
        bucket.append(sent.message)
        cachedMessages[channelId] = bucket
        if let reply = sent.astridReply, reply.responder != .nobody { expectAnswer(channelId: channelId) }
        refreshOutboxCounts()
        return sent
    }

    /// Take a message out of this device's transcript. Chat has no delete on the server; a
    /// message not yet sent is not sent.
    func deleteMessage(id: String, channelId: String) async throws {
        cachedMessages[channelId]?.removeAll { $0.id == id }
        if id.hasPrefix("temp_") { stopWaiting(channelId: channelId) }
        try await core.run(CoreCommand(kind: "forgetChatMessage", ["messageId": .value(id)]))
        refreshOutboxCounts()
    }

    /// Counts the core already gave (a delivery carries them), shown without asking again.
    func showOutboxCounts(pending: Int, failed _: Int) {
        if pending != pendingOperationsCount { pendingOperationsCount = pending }
    }

    private func refreshOutboxCounts() {
        struct Stats: Decodable { let pending: Int; let running: Int }
        _Concurrency.Task {
            guard let stats = try? await core.run(CoreCommand(kind: "outboxStats"), as: Stats.self) else { return }
            pendingOperationsCount = stats.pending + stats.running
        }
    }

    /// Clear what the panels read (sign-out; the core wipes its own cache there too).
    func clearCache() {
        cachedMessages = [:]
        channelForList = [:]
        hasMore = [:]
        typingAgent = [:]
        lastFetchTime = [:]
        quietTimers.values.forEach { $0.cancel() }
        quietTimers = [:]
        expectingComputer = []
        // An answer still on its way belongs to the person who left.
        computerReads = computerReads.mapValues { $0 + 1 }
        computerStatus = [:]
    }

    // MARK: - Agents

    /// Fetch available agents through ChatService so views do not couple directly to the API
    /// client. The raw agent models are useful in settings screens, while chat input can map them
    /// to mentionable users.
    func fetchAvailableAgents(useCacheOnFailure: Bool = true) async throws -> [AvailableAgent] {
        do {
            let agents = try await core.run(AvailableAgentCommands.list(), as: AvailableAgentsResponse.self).agents
            AIAgentCache.shared.save(agents.map(Self.agentUser))
            return agents
        } catch {
            let cachedUsers = AIAgentCache.known
            if useCacheOnFailure, !cachedUsers.isEmpty {
                return cachedUsers.map {
                    AvailableAgent(id: $0.id, name: $0.displayName, email: $0.email ?? "",
                                   image: $0.image, service: $0.aiAgentType ?? "")
                }
            }
            throw error
        }
    }

    /// The models that can power the default assistant: only what the server can run itself
    /// (`?serverRun=true`). NOT cached — the mention cache must keep the unfiltered list, which
    /// includes polling agents that cannot power the assistant but can be assigned (AITD-297).
    func fetchServerRunAgents() async throws -> [AvailableAgent] {
        try await core.run(AvailableAgentCommands.list(serverRunOnly: true), as: AvailableAgentsResponse.self).agents
    }

    func fetchAvailableAgentUsers(useCacheOnFailure: Bool = true) async throws -> [User] {
        try await fetchAvailableAgents(useCacheOnFailure: useCacheOnFailure).map(Self.agentUser)
    }

    private static func agentUser(_ agent: AvailableAgent) -> User {
        User(id: agent.id, email: agent.email, name: agent.name, image: agent.image, createdAt: nil,
             defaultDueTime: nil, isPending: nil, isAIAgent: true, aiAgentType: agent.service)
    }

    // MARK: - AI Assistant (on-device / agent response)
    //
    // The settings are refreshed on every send, so they are cached briefly to avoid a round-trip
    // per message.

    private var cachedAIAssistantSettings: (value: AIAssistantSettings, fetchedAt: Date)?
    private let aiAssistantSettingsTTL: TimeInterval = 60
    private static let onDeviceChosenKey = "astrid_on_device_chosen"

    /// Whether the on-device model is the chosen assistant, as this device last heard. Kept across
    /// launches because a message is sent with it: a send must not wait for the network, least of
    /// all offline. Never heard is no, and the server decides.
    var isOnDeviceAstridChosen: Bool { defaults.bool(forKey: Self.onDeviceChosenKey) }

    /// Keep what the server said about the assistant.
    func remember(_ settings: AIAssistantSettings) {
        cachedAIAssistantSettings = (settings, Date())
        defaults.set(settings.isOnDeviceModel, forKey: Self.onDeviceChosenKey)
    }

    private var ownComputerHeardAt: Date?
    private static let ownComputerKey = "astrid_own_computer_chosen"

    /// Whether the person chose "I run it" for Messages, as this device last heard, kept like the
    /// on-device choice and for the same reason. Then their computer answers, and this device must
    /// not (ADEV-1286).
    var isOwnComputerChosen: Bool { defaults.bool(forKey: Self.ownComputerKey) }

    private static let serviceKey = "astrid_service_answers_messages"

    /// Whether this server's organization answers Messages for everyone, as this device last heard,
    /// kept for the same reason. Nobody chooses then, and this device must not answer (ADEV-1388).
    var isServiceAnswering: Bool { defaults.bool(forKey: Self.serviceKey) }

    /// The server keeps where each message is: someone other than its own model answers.
    private var answersHaveState: Bool { isOwnComputerChosen || isServiceAnswering }

    /// Keep who answers Messages. Nil is a server that does not offer the choice: Astrid does, or
    /// the organization's service.
    func rememberMessagesMode(_ mode: AgentExecutionMode?, byService: Bool = false) {
        ownComputerHeardAt = Date()
        let chosen = mode == .polling
        guard chosen != isOwnComputerChosen || byService != isServiceAnswering else { return }
        objectWillChange.send()
        defaults.set(chosen, forKey: Self.ownComputerKey)
        defaults.set(byService, forKey: Self.serviceKey)
        // Heard while a conversation is open: its state may be waiting to be read.
        refreshOpenComputers()
    }

    /// Hear the choices again when they may have changed, for the next send.
    ///
    /// - Parameter force: something just showed that what this device knew is out of date.
    func refreshAssistantChoice(force: Bool = false) async {
        if force {
            cachedAIAssistantSettings = nil
            ownComputerHeardAt = nil
        }
        _ = try? await getAIAssistantSettings()
        if let heard = ownComputerHeardAt, Date().timeIntervalSince(heard) < aiAssistantSettingsTTL { return }
        guard let answer = try? await core.run(CopilotCommands.modes(), as: AgentModesResponse.self)
        else { return }
        rememberMessagesMode(answer.modes[AgentHubModel.messagesMailbox], byService: answer.serviceAnswersMessages)
    }

    /// The user's AI assistant settings, from a short in-memory cache so the on-device-model gate
    /// does not re-fetch on every keystroke.
    func getAIAssistantSettings() async throws -> AIAssistantSettings {
        if let cached = cachedAIAssistantSettings,
           Date().timeIntervalSince(cached.fetchedAt) < aiAssistantSettingsTTL {
            return cached.value
        }
        let settings = try await AstridAPIClient.shared.getAIAssistantSettings()
        remember(settings)
        return settings
    }

    /// Forget the assistant settings: they belong to the person signing out.
    func forgetAIAssistantSettings() {
        cachedAIAssistantSettings = nil
        defaults.removeObject(forKey: Self.onDeviceChosenKey)
        ownComputerHeardAt = nil
        defaults.removeObject(forKey: Self.ownComputerKey)
        defaults.removeObject(forKey: Self.serviceKey)
    }

    /// Update the user's AI-assistant settings, then refresh the short-lived cache.
    @discardableResult
    func updateAIAssistantSettings(
        defaultAgentId: String? = nil,
        preferredService: String? = nil
    ) async throws -> AIAssistantSettings {
        let settings = try await AstridAPIClient.shared.updateAIAssistantSettings(
            defaultAgentId: defaultAgentId, preferredService: preferredService)
        remember(settings)
        return settings
    }

    /// Post an on-device AI agent's response to a chat channel.
    func postAgentResponse(channelId: String, content: String) async throws {
        try await core.run(CoreCommand(kind: "postAgentResponse", [
            "channelId": .value(channelId), "content": .value(content),
        ]))
    }

    /// Ask the server to answer as Astrid after all, when this device was to and could not. For
    /// that alone: a send asks for itself (`sendMessage(askAstrid:)`). `messageId` may still be
    /// temporary; the core then asks once the message is delivered (ADEV-1303).
    func requestServerAstridResponse(channelId: String, messageId: String, content: String) async throws {
        try await core.run(CoreCommand(kind: "requestAstridResponse", [
            "channelId": .value(channelId), "messageId": .value(messageId), "content": .value(content),
        ]))
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let chatMessageDidSync = Notification.Name("chatMessageDidSync")
}
