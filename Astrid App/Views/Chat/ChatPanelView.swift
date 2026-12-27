import SwiftUI
import Combine
import os.log

private let logger = Logger(subsystem: Brand.logSubsystem, category: "ChatPanel")

/// Main chat panel for a list — resolves channel, displays messages, handles input.
///
/// One panel per list (ADEV-1271): beside a list on iPad it stays on screen when another list is
/// opened, and kept the first list's messages, draft and reply. The identity lives here, not in the
/// hosts, so no host can forget it. The Mac's `MacChatPanelView` does the same.
struct ChatPanelView: View {
    let listId: String
    var onSignedIn: (() -> Void)?  // Called after successful sign-in to redirect

    var body: some View {
        ListChatPanel(listId: listId, onSignedIn: onSignedIn).id(listId)
    }

    /// How big Astrid is when there are no messages (ADEV-1182): the size an empty list draws her,
    /// so the two match side by side, and smaller in the narrow pane beside a board, where the
    /// full size leaves her words about 70 points.
    static func emptyDensity(width: CGFloat?) -> EmptyStateDensity {
        guard let width else { return .regular }
        return width <= iPadPaneLayout.messagesWidthBesideBoard ? .compact : .regular
    }
}

/// The panel of one list, for that list's whole life on screen.
private struct ListChatPanel: View {
    @Environment(\.colorScheme) var colorScheme
    @ThemedPalette private var palette
    @AppStorage("themeMode") private var themeMode: String = "ocean"
    let listId: String
    var onSignedIn: (() -> Void)?

    @StateObject private var chatService = ChatService.shared
    @StateObject private var networkMonitor = NetworkMonitor.shared
    @ObservedObject private var core = AppCore.shared

    @State private var channelId: String?
    @State private var isLoadingChannel = true
    @State private var channelError: String?
    @State private var messages: [ChatMessage] = []
    @State private var replyingTo: ChatMessage?
    @State private var availableAgents: [User] = []  // AI agents for @mention
    @State private var panelWidth: CGFloat?  // nil until laid out

    // Fallback poll, used only while the live stream is down — see ChatPollingPolicy
    @State private var pollTimer: Timer?

    // Sign-in sheet for unauthenticated users
    @State private var showingSignInSheet = false

    /// Whether the user has a real server session (not just local offline mode)
    private var isSignedInToServer: Bool {
        (try? KeychainService.shared.getSessionCookie()) != nil
    }

    private var effectiveTheme: String {
        ThemeMode.resolvedName(themeMode, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isLoadingChannel {
                Spacer()
                ProgressView()
                    .tint(Theme.accent)
                Text("Loading chat...")
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textMuted)
                    .padding(.top, Theme.spacing8)
                Spacer()
            } else if !isSignedInToServer {
                // Not signed in — show sign-in prompt
                Spacer()
                VStack(spacing: Theme.spacing16) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 36))
                        .foregroundColor(palette.textMuted)
                    Text("List comments and agents require sign-in.")
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button {
                        showingSignInSheet = true
                    } label: {
                        Text("Sign In Now")
                            .font(Theme.Typography.body())
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .padding(.horizontal, Theme.spacing24)
                            .padding(.vertical, Theme.spacing12)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    }
                    .buttonStyle(.plain)
                }
                .padding(Theme.spacing24)
                Spacer()
            } else if let error = channelError {
                Spacer()
                VStack(spacing: Theme.spacing12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32))
                        .foregroundColor(Theme.warning)
                    Text(error)
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        _Concurrency.Task { await loadChannel() }
                    }
                    .font(Theme.Typography.body())
                    .foregroundColor(Theme.accent)
                }
                .padding(Theme.spacing24)
                Spacer()
            } else {
                // Offline indicator
                if !networkMonitor.isConnected {
                    HStack(spacing: Theme.spacing4) {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 12))
                        Text("Offline — messages will sync when connected")
                            .font(Theme.Typography.caption2())
                    }
                    .foregroundColor(palette.textMuted)
                    .padding(.horizontal, Theme.spacing12)
                    .padding(.vertical, Theme.spacing4)
                    .frame(maxWidth: .infinity)
                    .background(palette.bgSecondary)
                }

                // Messages
                if messages.isEmpty && !chatService.isLoading {
                    Spacer()
                    // Astrid says it, as on the Mac (`MacEmptyCopy.chatEmpty`) and the web (ADEV-1182).
                    AstridSpeechBubble(message: NSLocalizedString("chat.empty", comment: "No messages yet"),
                                       detail: NSLocalizedString("chat.empty.hint", comment: "Start a conversation or @mention an AI agent"),
                                       density: ChatPanelView.emptyDensity(width: panelWidth),
                                       messageIdentifier: "emptyState.chatEmpty")
                        .padding(.horizontal, Theme.spacing24)
                    Spacer()
                } else {
                    ChatMessageListView(
                        messages: messages,
                        hasMore: chatService.hasMore[channelId ?? ""] ?? false,
                        isLoading: chatService.isLoading,
                        currentUserId: AuthManager.shared.userId,
                        onLoadMore: {
                            if let channelId = channelId {
                                try? await chatService.loadMoreMessages(channelId: channelId)
                            }
                        },
                        onReply: { message in
                            replyingTo = message
                        }
                    )
                    // Task ids in chat link (AITD-439); `#N` means this list's board.
                    .environment(\.taskIdentifierLinks, TaskIdentifiers.LinkContext.forList(
                        listId: listId, lists: ListService.shared.lists, projects: ProjectService.shared.projects))
                }

                // An answer on its way: working, or waiting for the person's own computer
                if let status = chatService.statusLine(channelId: channelId) {
                    ChatStatusLineView(status: status)
                }

                // Floating input (matches QuickAddTaskView treatment)
                if let channelId = channelId {
                    ChatInputView(
                        channelId: channelId,
                        listId: listId,
                        availableAgents: availableAgents,
                        replyingTo: replyingTo,
                        onCancelReply: { replyingTo = nil }
                    )
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .sheet(isPresented: $showingSignInSheet, onDismiss: {
            // After sign-in sheet closes, check if user is now authenticated
            if isSignedInToServer {
                onSignedIn?()
            }
        }) {
            NavigationStack {
                LoginView()
            }
            .onReceive(AuthManager.shared.$isAuthenticated) { _ in
                dismissSignInSheetIfSignedIn()
            }
            .onReceive(NotificationCenter.default.publisher(for: .networkDidBecomeAvailable)) { _ in
                dismissSignInSheetIfSignedIn()
            }
        }
        // Behind the list's own tasks, which matter more (ADEV-1271).
        .task(priority: .utility) {
            await loadChannel()
        }
        .task(id: channelId) {
            if let channelId { await chatService.watchComputer(channelId: channelId) }
        }
        .onDisappear {
            stopPolling()
        }
        .onChange(of: core.isStreamLive) { _, _ in
            updatePolling()
        }
        .onChange(of: chatService.cachedMessages) { _, newValue in
            if let channelId = channelId {
                messages = newValue[channelId] ?? []
            }
        }
    }

    // MARK: - Channel Loading

    private func loadChannel() async {
        isLoadingChannel = true
        channelError = nil

        // Chat requires a real server session (not just local auth)
        let hasSession = (try? KeychainService.shared.getSessionCookie()) != nil
        guard hasSession else {
            isLoadingChannel = false
            // Will show sign-in prompt via the !isSignedInToServer check in body
            return
        }

        do {
            let resolvedChannelId: String
            if listId == "my-tasks" {
                // My Tasks uses a virtual channel scoped to the user
                let userId = AuthManager.shared.userId ?? "unknown"
                resolvedChannelId = try await chatService.resolveVirtualChannel(virtualKey: "virtual-chat:\(userId):my-tasks")
            } else {
                resolvedChannelId = try await chatService.resolveChannel(forListId: listId)
            }
            channelId = resolvedChannelId

            // Fetch messages
            let fetchedMessages = try await chatService.fetchMessages(channelId: resolvedChannelId)
            messages = fetchedMessages

            // Left for another list while this loaded: a poll started now would never be stopped.
            guard !_Concurrency.Task.isCancelled else { return }

            // The core's live stream keeps `cachedMessages` current; the poll is a fallback and
            // only runs while the stream is down.
            updatePolling()

            // Fetch available agents for @mention (fire-and-forget)
            _Concurrency.Task {
                do {
                    let agentUsers = try await chatService.fetchAvailableAgentUsers()
                    await MainActor.run { self.availableAgents = agentUsers }
                } catch {
                    // Use cached agents if API fails
                    let cached = AIAgentCache.known
                    if !cached.isEmpty { self.availableAgents = cached }
                }
            }
        } catch {
            logger.error("Failed to load chat channel for \(listId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            if networkMonitor.isConnected {
                channelError = "Could not load chat: \(error.localizedDescription)"
            } else {
                // Offline: try to show cached messages if channel was previously resolved
                if let cachedChannelId = chatService.channelForList[listId] {
                    channelId = cachedChannelId
                    messages = chatService.cachedMessages[cachedChannelId] ?? []
                } else {
                    channelError = "Chat not available offline"
                }
            }
        }

        isLoadingChannel = false
    }

    // MARK: - Polling Fallback

    /// Run the fallback poll only while the stream is down. Called on channel load and on every
    /// stream transition, so a chat left open on a healthy connection fetches nothing at all.
    private func updatePolling() {
        let shouldPoll = ChatPollingPolicy.shouldPoll(
            isStreamLive: core.isStreamLive,
            hasChannel: channelId != nil,
            isAuthenticated: AuthManager.shared.isAuthenticated
        )
        if shouldPoll {
            startPolling()
        } else {
            stopPolling()
        }
    }

    /// Refetch messages while SSE is not delivering them.
    private func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: ChatPollingPolicy.interval, repeats: true) { _ in
            _Concurrency.Task { @MainActor in
                guard AuthManager.shared.isAuthenticated else { return }
                guard let channelId = self.channelId else { return }
                do {
                    self.messages = try await chatService.refreshMessagesFromServer(channelId: channelId)
                } catch {
                    // Silent — polling failures are expected sometimes
                }
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Chat needs a real server session, and `AuthManager.isAuthenticated` is also true in
    /// local/offline mode — so the keychain, not the flag, is what decides here.
    private func dismissSignInSheetIfSignedIn() {
        if isSignedInToServer && showingSignInSheet {
            showingSignInSheet = false
        }
    }
}
