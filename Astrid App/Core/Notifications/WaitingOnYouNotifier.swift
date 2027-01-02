//  WaitingOnYouNotifier.swift
//  ADEV-793 (web ADEV-792): tell the signed-in person when a task starts waiting on them.
//
//  The server writes a bell row and a web push when an agent hands a task back with a question,
//  or escalates a stalled one (`attentionReason`). Where no push reaches this device, this posts a
//  LOCAL notification instead, from the tasks a sync brings in: one per card that `TaskAttention`
//  says waits on the viewer, the first time it is seen. Once the server delivers Apple's pushes
//  here (`PushRegistration`, ADEV-1745), the push is the one alert and nothing is posted. Both
//  open the task when tapped and come down when it is read or answered.
//  Shared by iOS and Mac (TaskService publishes on both).
//
//  It and the task's bell row are one notification (ADEV-1698): the same words when the server
//  sends them, and read in one place is gone from the other.

import Foundation
import UserNotifications

@MainActor
final class WaitingOnYouNotifier {
    static let shared = WaitingOnYouNotifier()

    /// `userInfo["type"]` of these notifications, and `action` of the server's push for the same
    /// thing; the tap routes on either (`NotificationTapRoute`).
    nonisolated static let notificationType = "waiting_on_you"
    /// The OS reports a dismissal only for a category that asks for it.
    nonisolated static let category = UNNotificationCategory(
        identifier: "WAITING_ON_YOU", actions: [], intentIdentifiers: [], options: .customDismissAction)
    nonisolated static let defaultsKey = "waitingOnYou.seenKeys"
    /// How long after its bell row a push can arrive and still be taken for that row's.
    nonisolated static let pushDelay: TimeInterval = 300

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
        /// The tasks that waited last time and no longer do: answered here or elsewhere.
        var answered: Set<String> = []
    }

    private let defaults: UserDefaults
    private let push: PushRegistration

    init(defaults: UserDefaults = .standard, push: PushRegistration? = nil) {
        self.defaults = defaults
        self.push = push ?? .shared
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
    /// `pushed`: the server's push tells them, so nothing is posted here.
    static func plan(tasks: [Task], viewerId: String?, seen: Set<String>?, pushed: Bool = false) -> Plan {
        let items = waiting(in: tasks, viewerId: viewerId)
        let keys = Set(items.map(\.key))
        guard let seen else { return Plan(notify: [], seen: keys) }
        let waiting = Set(items.map(\.task.id))
        let waited = Set(seen.compactMap { $0.split(separator: "|").first.map(String.init) })
        // Only of the tasks at hand: one missing from a partial read has not been answered.
        let answered = Set(tasks.map(\.id)).intersection(waited).subtracting(waiting)
        return Plan(notify: pushed ? [] : items.filter { !seen.contains($0.key) }, seen: keys, answered: answered)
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
    /// the inbox has caught up with it. A due reminder never is: it has no row. The server's push does
    /// not say when the task was handed back, so its own arrival stands in, less `pushDelay`.
    nonisolated static func isRead(userInfo: [AnyHashable: Any], deliveredAt: Date? = nil,
                                   in inbox: NotificationInbox) -> Bool {
        guard case .open(let subject) = NotificationTapRoute.route(userInfo: userInfo) else { return false }
        let hasItsRow = switch subject {
        case .task(let id):
            ((userInfo["since"] as? TimeInterval).map(Date.init(timeIntervalSince1970:))
                ?? deliveredAt?.addingTimeInterval(-pushDelay)).map {
                !rows(about: id, since: $0, in: inbox).isEmpty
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
        let plan = Self.plan(tasks: tasks, viewerId: viewerId, seen: stored, pushed: push.delivers(to: viewerId))
        if stored != plan.seen { defaults.set(Array(plan.seen).sorted(), forKey: storeKey) }
        if !plan.answered.isEmpty {
            await Self.takeDown { Self.isAbout(plan.answered, userInfo: $0.request.content.userInfo) }
        }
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
        await Self.takeDown {
            Self.isRead(userInfo: $0.request.content.userInfo, deliveredAt: $0.date, in: inbox)
        }
    }

    /// Whether this says one of `taskIds` waits. A due reminder for the same task does not.
    nonisolated static func isAbout(_ taskIds: Set<String>, userInfo: [AnyHashable: Any]) -> Bool {
        guard case .open(.task(let id)) = NotificationTapRoute.route(userInfo: userInfo) else { return false }
        return taskIds.contains(id)
    }

    static func takeDown(where isDone: (UNNotification) -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let done = await center.deliveredNotifications().filter(isDone).map(\.request.identifier)
        if !done.isEmpty { center.removeDeliveredNotifications(withIdentifiers: done) }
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
        // Ours says so in `type`, the server's push in `action` (ADEV-1745).
        if [userInfo["type"], userInfo["action"]].contains(where: { $0 as? String == WaitingOnYouNotifier.notificationType }) {
            return .open(.task(taskId))
        }
        return .reminder(taskId)
    }
}
