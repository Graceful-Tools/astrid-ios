//  WaitingOnYouNotifier.swift
//  ADEV-793 (web ADEV-792): tell the signed-in person when a task starts waiting on them.
//
//  The server writes a bell row and a web push when an agent hands a task back with a question,
//  or escalates a stalled one (`attentionReason`). The Apple apps register for no remote push, so
//  this posts a LOCAL notification instead, from the tasks a sync brings in: one per card that
//  `TaskAttention` says waits on the viewer, the first time it is seen. A tap opens the task.
//  Shared by iOS and Mac (TaskService publishes on both).
//
//  It and the task's bell row are one notification (ADEV-1698): the same words when the server
//  sends them, and read in one place is gone from the other.

import Foundation
import UserNotifications

@MainActor
final class WaitingOnYouNotifier {
    static let shared = WaitingOnYouNotifier()

    /// `userInfo["type"]` of these notifications; the tap routes on it (`NotificationTapRoute`).
    nonisolated static let notificationType = "waiting_on_you"
    /// The OS reports a dismissal only for a category that asks for it.
    nonisolated static let category = UNNotificationCategory(
        identifier: "WAITING_ON_YOU", actions: [], intentIdentifiers: [], options: .customDismissAction)
    nonisolated static let defaultsKey = "waitingOnYou.seenKeys"

    /// A card waiting on the viewer, and why.
    nonisolated struct Item {
        let task: Task
        let reason: TaskAttention.Reason

        /// Changes when the task is handed back again, so a second question notifies again.
        var key: String {
            "\(task.id)|\(reason.rawValue)|\(Int(task.attentionAt?.timeIntervalSince1970 ?? 0))"
        }
    }

    nonisolated struct Plan {
        let notify: [Item]
        /// The keys of every card waiting now; what the next pass compares against.
        let seen: Set<String>
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Rules (pure)

    /// The open cards waiting on `viewerId`: an attention reason `TaskAttention` draws, on a card
    /// assigned to them. Nobody signed in, nothing waits.
    static func waiting(in tasks: [Task], viewerId: String?) -> [Item] {
        guard let viewerId else { return [] }
        return tasks.compactMap { task in
            guard let reason = TaskAttention.reason(of: task),
                  AssigneeResolver.assigneeIds(of: task).contains(viewerId) else { return nil }
            return Item(task: task, reason: reason)
        }
    }

    /// What to post now. `seen` nil is the first pass on this device: it records what already
    /// waits without posting, so installing the build does not fire one per old card.
    static func plan(tasks: [Task], viewerId: String?, seen: Set<String>?) -> Plan {
        let items = waiting(in: tasks, viewerId: viewerId)
        let keys = Set(items.map(\.key))
        guard let seen else { return Plan(notify: [], seen: keys) }
        return Plan(notify: items.filter { !seen.contains($0.key) }, seen: keys)
    }

    /// The server's words when it sent some for this (`row`). Otherwise "Waiting on you", the
    /// card's reason and the task's title, in the board card's copy.
    nonisolated static func content(for item: Item, row: InboxNotification? = nil) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if let row, let title = row.title {
            content.title = title
            content.body = row.body ?? item.task.title
        } else {
            content.title = withoutAge(NSLocalizedString("board.card.waiting_on_you", comment: ""))
            if let key = item.reason.copyKey {
                content.subtitle = withoutAge(NSLocalizedString(key, comment: ""))
            } else {
                content.subtitle = NSLocalizedString("board.card.new_question", comment: "")
            }
            content.body = item.task.title
        }
        content.sound = .default
        content.categoryIdentifier = category.identifier
        content.userInfo = ["taskId": item.task.id, "type": notificationType]
        if let since = item.task.attentionAt { content.userInfo["since"] = since.timeIntervalSince1970 }
        return content
    }

    /// The card copy carries " · <how long ago>"; a notification is now.
    nonisolated private static func withoutAge(_ copy: String) -> String {
        copy.replacingOccurrences(of: " · %@", with: "")
    }

    /// The task's rows from this hand-back on. Empty until the inbox has caught up with it: older
    /// rows, read long ago, say nothing about a new question.
    nonisolated static func rows(about taskId: String, since: Date, in inbox: NotificationInbox) -> [InboxNotification] {
        inbox.notifications.filter { row in
            guard row.taskId == taskId, let createdAt = row.createdAt.flatMap(WireDate.date(from:)) else { return false }
            // `since` has been through the task's own date form, which may drop the fraction.
            return createdAt >= since.addingTimeInterval(-1)
        }
    }

    /// Whether the person has read this on some device: nothing about its task or chat is unread, and
    /// the inbox has caught up with it. A due reminder never is: it has no row.
    nonisolated static func isRead(userInfo: [AnyHashable: Any], in inbox: NotificationInbox) -> Bool {
        guard case .open(let subject) = NotificationTapRoute.route(userInfo: userInfo) else { return false }
        let hasItsRow = switch subject {
        case .task(let id):
            (userInfo["since"] as? TimeInterval).map {
                !rows(about: id, since: Date(timeIntervalSince1970: $0), in: inbox).isEmpty
            } ?? false
        case .chat:
            (userInfo["messageId"] as? String).map { messageId in
                inbox.notifications.contains { subject.covers($0) && $0.chatMessageId == messageId }
            } ?? false
        }
        return hasItsRow && !inbox.notifications.contains { subject.covers($0) && !$0.isRead }
    }

    // MARK: - Posting

    /// Compare the tasks a sync published with what this device has seen, and post the new ones.
    func notify(for tasks: [Task], viewerId: String?) async {
        guard let viewerId else { return }
        let storeKey = "\(Self.defaultsKey).\(viewerId)"
        let stored = defaults.stringArray(forKey: storeKey).map(Set.init)
        let plan = Self.plan(tasks: tasks, viewerId: viewerId, seen: stored)
        if stored != plan.seen { defaults.set(Array(plan.seen).sorted(), forKey: storeKey) }
        guard !plan.notify.isEmpty, ReminderSettings.shared.pushEnabled else { return }

        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let inbox = (try? await NotificationsModel.Source.live.refresh()) ?? NotificationInbox()
        for item in plan.notify {
            let row = item.task.attentionAt.flatMap { Self.rows(about: item.task.id, since: $0, in: inbox).first }
            let content = Self.content(for: item, row: row)
            guard !Self.isRead(userInfo: content.userInfo, in: inbox) else { continue }
            let request = UNNotificationRequest(identifier: "waiting_\(item.task.id)", content: content, trigger: nil)
            do {
                try await center.add(request)
            } catch {
                AppLog.debug("❌ [WaitingOnYou] Failed to post for task \(item.task.id): \(error)")
            }
        }
    }

    // MARK: - Taking down

    /// Take down what was read elsewhere.
    func takeDownRead(in inbox: NotificationInbox) async {
        guard !inbox.notifications.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let read = await center.deliveredNotifications().map(\.request)
            .filter { Self.isRead(userInfo: $0.content.userInfo, in: inbox) }
            .map(\.identifier)
        if !read.isEmpty { center.removeDeliveredNotifications(withIdentifiers: read) }
    }
}

/// Where a tapped notification goes (ADEV-793). A "waiting on you" notification opens the task, and
/// the server's chat mention its list's messages (ADEV-1704); a due-date reminder opens the
/// reminder card, as before.
nonisolated enum NotificationTapRoute: Equatable {
    /// `action` of the server's push for a mention in a list's messages. It carries `channelId`,
    /// `messageId` and `listId`.
    static let chatMentionAction = "chat_mention"

    case open(NotificationSubject)
    case reminder(String)

    static func route(userInfo: [AnyHashable: Any]) -> NotificationTapRoute? {
        if userInfo["action"] as? String == chatMentionAction, let channelId = userInfo["channelId"] as? String {
            return .open(.chat(channelId: channelId, listId: userInfo["listId"] as? String))
        }
        guard let taskId = userInfo["taskId"] as? String else { return nil }
        if userInfo["type"] as? String == WaitingOnYouNotifier.notificationType { return .open(.task(taskId)) }
        return .reminder(taskId)
    }
}
