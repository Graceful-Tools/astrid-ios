//  NotificationsModel.swift
//  The recent notifications behind the sidebar's bell, iOS and Mac (ADEV-1407; web
//  `components/notification-bell.tsx`).
//
//  astrid-core holds the inbox (`services/notifications.rs`): it caches it, refreshes it on every
//  sync pass and says when it moved. This keeps what the bell draws and the words for it.

import AstridCore
import Combine
import Foundation

/// The core's answer to every notification command.
nonisolated struct NotificationInbox: Decodable, Equatable, Sendable {
    /// The server's count, which can be more than the rows below hold.
    var unreadCount = 0
    /// Newest first.
    var notifications: [InboxNotification] = []

    /// The inbox with the rows that match read.
    func read(where matches: (InboxNotification) -> Bool) -> NotificationInbox {
        var inbox = self
        for index in inbox.notifications.indices
        where !inbox.notifications[index].isRead && matches(inbox.notifications[index]) {
            inbox.notifications[index].isRead = true
            inbox.unreadCount = max(0, inbox.unreadCount - 1)
        }
        return inbox
    }
}

nonisolated struct InboxNotification: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    /// Text, not an enum: a kind a newer server adds still draws.
    let kind: String
    /// Who did it, as the server names them for this reader. Nil when it cannot say.
    var actorName: String?
    /// What the row says, in the server's words. Nil from an older server; the app words it then.
    var title: String?
    var body: String?
    let taskId: String?
    /// Nil when the task is gone.
    let taskTitle: String?
    let taskIdentifier: String?
    var isRead: Bool
    let createdAt: String?
    /// Set instead of the task for a mention in a list's messages (ADEV-1704). All nil on a task's
    /// row and from an older server.
    var chatChannelId: String?
    var chatMessageId: String?
    var chatListId: String?

    var subject: NotificationSubject? {
        if let chatChannelId { return .chat(channelId: chatChannelId, listId: chatListId) }
        return taskId.map(NotificationSubject.task)
    }

    /// What a tap opens, or nil when it is gone. A deleted task leaves its id behind with no title;
    /// a chat needs a list whose messages this person still has.
    func subjectToOpen(hasMessages: (_ listId: String) -> Bool) -> NotificationSubject? {
        switch subject {
        case .task where taskTitle == nil: nil
        case .chat(_, let listId): listId.map(hasMessages) == true ? subject : nil
        default: subject
        }
    }
}

/// What a notification is about: what a tap opens, and what is read once it was opened.
nonisolated enum NotificationSubject: Equatable, Sendable {
    case task(String)
    /// A list's messages. `listId` is nil when the server names no list for the chat.
    case chat(channelId: String, listId: String?)

    /// Everything about one task, or every mention in one chat.
    func covers(_ row: InboxNotification) -> Bool {
        switch self {
        case .task(let id): row.taskId == id
        case .chat(let channelId, _): row.chatChannelId == channelId
        }
    }

    var markReadCommand: CoreCommand {
        switch self {
        case .task(let id): CoreCommand(kind: "markTaskNotificationsRead", ["taskIds": .value([id])])
        case .chat(let id, _): CoreCommand(kind: "markChatNotificationsRead", ["channelIds": .value([id])])
        }
    }
}

@MainActor
final class NotificationsModel: ObservableObject {
    static let shared = NotificationsModel(onInbox: { inbox in
        _Concurrency.Task { await WaitingOnYouNotifier.shared.takeDownRead(in: inbox) }
    })

    /// Web asks for the latest 20; the core keeps 50.
    static let shownLimit = 20

    @Published private(set) var unreadCount = 0
    @Published private(set) var items: [InboxNotification] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    /// The core's commands, as closures so a test can stand in for them.
    struct Source {
        var cached: @MainActor () async throws -> NotificationInbox
        var refresh: @MainActor () async throws -> NotificationInbox
        var markAllRead: @MainActor () async throws -> NotificationInbox
        var markRead: @MainActor (_ subject: NotificationSubject) async throws -> NotificationInbox

        static let core = Source(
            cached: { try await run(CoreCommand(kind: "notifications")) },
            refresh: { try await run(CoreCommand(kind: "refreshNotifications")) },
            markAllRead: { try await run(CoreCommand(kind: "markAllNotificationsRead")) },
            markRead: { try await run($0.markReadCommand) })

        #if DEBUG
        /// A UI test's inbox, more rows than fit: all about one task, under a mention in
        /// `chatListId`'s messages when there is one.
        static func standIn(taskId: String, chatListId: String?) -> Source {
            let mention = chatListId.map {
                InboxNotification(id: "ui-test-chat", kind: "mentioned", title: "Claude mentioned you", body: "In messages",
                                  taskId: nil, taskTitle: nil, taskIdentifier: nil, isRead: false,
                                  createdAt: "2026-09-07T11:00:00Z", chatChannelId: "ui-test-chat",
                                  chatMessageId: "ui-test-message", chatListId: $0)
            }
            let tasks = (1...20).map {
                InboxNotification(id: "ui-test-\($0)", kind: "assigned", taskId: taskId, taskTitle: "Task \($0)",
                                  taskIdentifier: nil, isRead: $0 > 12, createdAt: "2026-09-07T11:00:00Z")
            }
            let inbox = NotificationInbox(unreadCount: mention == nil ? 12 : 13,
                                          notifications: [mention].compactMap { $0 } + tasks)
            return Source(cached: { inbox }, refresh: { inbox }, markAllRead: { inbox.read { _ in true } },
                          markRead: { inbox.read(where: $0.covers) })
        }
        #endif

        /// What the app itself uses: the core, except in a UI test that asked for a stand-in.
        static var live: Source {
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let taskId = UITestSession.notificationsTaskId(arguments: arguments) {
                return standIn(taskId: taskId, chatListId: UITestSession.notificationsChatListId(arguments: arguments))
            }
            #endif
            return core
        }

        private static func run(_ command: CoreCommand) async throws -> NotificationInbox {
            try await AppCore.shared.session.run(command, as: NotificationInbox.self)
        }
    }

    private let source: Source
    /// Told of every inbox the core answers with, all of its rows: the OS notifications follow it.
    private let onInbox: (NotificationInbox) -> Void
    /// Moves on when what is on its way no longer belongs here: a sign-out, or Mark all read.
    private var generation = 0
    private var isMarking = false

    init(source: Source? = nil, onInbox: @escaping (NotificationInbox) -> Void = { _ in }) {
        self.source = source ?? .live
        self.onInbox = onInbox
    }

    /// No account, or no server: nothing to be told about, so no bell.
    static func isOffered(userId: String?, isLocalOnly: Bool) -> Bool {
        userId != nil && !isLocalOnly
    }

    /// On appear, and again each time the list opens. What the core kept shows at once; the
    /// error shows only when there is nothing to show instead.
    func load() async {
        guard !isMarking else { return }
        let asked = generation
        isLoading = true
        if items.isEmpty, let kept = try? await source.cached(), asked == generation { show(kept) }
        do {
            let inbox = try await source.refresh()
            guard asked == generation else { return }
            receive(inbox)
            errorMessage = nil
        } catch {
            guard asked == generation else { return }
            AppLog.debug("❌ [Notifications] load failed: \((error as NSError).localizedDescription)")
            errorMessage = items.isEmpty ? NSLocalizedString("notificationBell.loadFailed", comment: "") : nil
        }
        isLoading = false
    }

    func markAllRead() async {
        guard unreadCount > 0, !isMarking else { return }
        errorMessage = nil
        if await !mark({ _ in true }, clearsAll: true, send: source.markAllRead) {
            errorMessage = NSLocalizedString("notificationBell.updateFailed", comment: "")
        }
    }

    /// A row or an OS notification was tapped: what it is about opens, and is read.
    @discardableResult
    func open(_ subject: NotificationSubject) -> _Concurrency.Task<Void, Never> {
        subject.open()
        return _Concurrency.Task { await markRead(subject) }
    }

    /// A row was opened, or an OS notification was tapped or dismissed: everything about that task,
    /// or every mention in that chat, is read on every device (ADEV-1698, ADEV-1704). Sent even when
    /// nothing here is unread, since the server can hold rows this device has not seen. A refusal is
    /// not worth a message: nobody asked for this by name.
    func markRead(_ subject: NotificationSubject) async {
        _ = await mark(subject.covers, clearsAll: false) { try await self.source.markRead(subject) }
    }

    /// False when the server refused, and what was on screen is back. Not when a later mark or a
    /// sign-out took over: that one answers for the screen.
    private func mark(_ matches: (InboxNotification) -> Bool, clearsAll: Bool,
                      send: () async throws -> NotificationInbox) async -> Bool {
        let before = NotificationInbox(unreadCount: unreadCount, notifications: items)
        generation += 1
        let asked = generation
        isMarking = true
        isLoading = false
        // The badge clears on the tap, as the core's own cache does.
        var marked = before.read(where: matches)
        if clearsAll { marked.unreadCount = 0 }
        show(marked)
        defer { if asked == generation { isMarking = false } }
        do {
            let inbox = try await send()
            if asked == generation { receive(inbox) }
            return true
        } catch {
            guard asked == generation else { return true }
            AppLog.debug("❌ [Notifications] mark read failed: \((error as NSError).localizedDescription)")
            show(before)
            return false
        }
    }

    /// Sign-out, or somebody else signing in.
    func clear() {
        generation += 1
        isMarking = false
        isLoading = false
        errorMessage = nil
        show(NotificationInbox())
    }

    /// The core refreshed its inbox: read it back. No network.
    func coreDidChange(_ change: CoreChange) {
        _Concurrency.Task {
            guard !isMarking else { return }
            let asked = generation
            if let kept = try? await source.cached(), asked == generation { receive(kept) }
        }
    }

    private func receive(_ inbox: NotificationInbox) {
        show(inbox)
        onInbox(inbox)
    }

    private func show(_ inbox: NotificationInbox) {
        let latest = Array(inbox.notifications.prefix(Self.shownLimit))
        if unreadCount != inbox.unreadCount { unreadCount = inbox.unreadCount }
        if items != latest { items = latest }
    }
}

/// The bell's words, web's `notificationBell.*`. The core names a kind and leaves the words to
/// the app.
enum NotificationsWording {
    static var title: String { NSLocalizedString("Notifications", comment: "") }

    /// The badge's text; nil draws no badge.
    static func badge(unread: Int) -> String? {
        guard unread > 0 else { return nil }
        return unread > 9 ? "9+" : "\(unread)"
    }

    static func accessibilityLabel(unread: Int) -> String {
        unread > 0 ? "\(title), \(unread)" : title
    }

    static func kind(_ kind: String) -> String {
        switch kind {
        case "assigned": return NSLocalizedString("notificationBell.kinds.assigned", comment: "")
        case "mentioned": return NSLocalizedString("notificationBell.kinds.mentioned", comment: "")
        case "replied": return NSLocalizedString("notificationBell.kinds.replied", comment: "")
        case "commented": return NSLocalizedString("notificationBell.kinds.commented", comment: "")
        case "status_changed": return NSLocalizedString("notificationBell.kinds.statusChanged", comment: "")
        case "completed": return NSLocalizedString("tasks.completed", comment: "")
        case "agent_quiet": return NSLocalizedString("notificationBell.kinds.agentQuiet", comment: "")
        default: return NSLocalizedString("notificationBell.taskUpdate", comment: "")
        }
    }

    /// What happened and who did it, in the server's words, which are its push's too (ADEV-1698).
    /// From an older server "Comment from Claude", or the kind's plain words without a name.
    static func headline(_ item: InboxNotification) -> String {
        if let title = item.title { return title }
        guard let name = item.actorName, !name.isEmpty else { return kind(item.kind) }
        let from: String
        switch item.kind {
        case "assigned": from = NSLocalizedString("notification_bell.from.assigned", comment: "")
        case "mentioned": from = NSLocalizedString("notification_bell.from.mentioned", comment: "")
        case "replied": from = NSLocalizedString("notification_bell.from.replied", comment: "")
        case "commented": from = NSLocalizedString("notification_bell.from.commented", comment: "")
        default: return kind(item.kind)
        }
        return String(format: from, name)
    }

    /// Under the headline: the server's body, or the task from an older server.
    static func detail(_ item: InboxNotification) -> String {
        item.title == nil ? task(item) : item.body ?? task(item)
    }

    /// "AST-142 · Book flights", or "Task update" when the task is gone.
    static func task(_ item: InboxNotification) -> String {
        guard let title = item.taskTitle else { return NSLocalizedString("notificationBell.taskUpdate", comment: "") }
        guard let identifier = item.taskIdentifier, !identifier.isEmpty else { return title }
        return "\(identifier) · \(title)"
    }

    /// "Sep 7, 11:00 AM", in the reader's own form.
    static func when(_ item: InboxNotification) -> String? {
        guard let createdAt = item.createdAt, let date = WireDate.date(from: createdAt) else { return nil }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
