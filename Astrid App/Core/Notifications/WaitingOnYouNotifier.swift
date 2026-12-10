//  WaitingOnYouNotifier.swift
//  ADEV-793 (web ADEV-792): tell the signed-in person when a task starts waiting on them.
//
//  The server writes a bell row and a web push when an agent hands a task back with a question,
//  or escalates a stalled one (`attentionReason`). The Apple apps register for no remote push, so
//  this posts a LOCAL notification instead, from the tasks a sync brings in: one per card that
//  `TaskAttention` says waits on the viewer, the first time it is seen. A tap opens the task.
//  Shared by iOS and Mac (TaskService publishes on both).

import Foundation
import UserNotifications

@MainActor
final class WaitingOnYouNotifier {
    static let shared = WaitingOnYouNotifier()

    /// `userInfo["type"]` of these notifications; the tap routes on it (`NotificationTapRoute`).
    nonisolated static let notificationType = "waiting_on_you"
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

    /// "Waiting on you", the card's reason, the task's title. The copy is the board card's.
    nonisolated static func content(for item: Item) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = withoutAge(NSLocalizedString("board.card.waiting_on_you", comment: ""))
        if let key = item.reason.copyKey {
            content.subtitle = withoutAge(NSLocalizedString(key, comment: ""))
        } else {
            content.subtitle = NSLocalizedString("board.card.new_question", comment: "")
        }
        content.body = item.task.title
        content.sound = .default
        content.userInfo = ["taskId": item.task.id, "type": notificationType]
        return content
    }

    /// The card copy carries " · <how long ago>"; a notification is now.
    nonisolated private static func withoutAge(_ copy: String) -> String {
        copy.replacingOccurrences(of: " · %@", with: "")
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
        for item in plan.notify {
            let request = UNNotificationRequest(identifier: "waiting_\(item.task.id)",
                                                content: Self.content(for: item), trigger: nil)
            do {
                try await center.add(request)
            } catch {
                AppLog.debug("❌ [WaitingOnYou] Failed to post for task \(item.task.id): \(error)")
            }
        }
    }
}

/// Where a tapped notification goes (ADEV-793). A "waiting on you" notification opens the task;
/// a due-date reminder opens the reminder card, as before.
nonisolated enum NotificationTapRoute: Equatable {
    case openTask(String)
    case reminder(String)

    static func route(userInfo: [AnyHashable: Any]) -> NotificationTapRoute? {
        guard let taskId = userInfo["taskId"] as? String else { return nil }
        if userInfo["type"] as? String == WaitingOnYouNotifier.notificationType { return .openTask(taskId) }
        return .reminder(taskId)
    }
}
