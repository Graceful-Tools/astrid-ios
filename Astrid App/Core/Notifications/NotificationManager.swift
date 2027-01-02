import Foundation
import UserNotifications

/// NotificationManager handles local notifications for task due dates
/// Integrates with ReminderSettings to schedule notifications based on user preferences
@MainActor
class NotificationManager {
    static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private let settings = ReminderSettings.shared

    private init() {
        // Set delegate to handle notification taps
        center.delegate = NotificationDelegate.shared
    }

    // MARK: - Permission Management

    /// Request notification permissions from user
    func requestPermission() async throws -> Bool {
        let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        if granted { await PushRegistration.shared.refresh() }
        return granted
    }

    /// Check current notification permission status
    func checkPermissionStatus() async -> UNAuthorizationStatus {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus
    }

    // MARK: - Schedule Notifications

    /// Schedule notification for a task with due date/time
    /// - Parameters:
    ///   - task: Task to schedule notification for
    func scheduleNotification(for task: Task) async throws {
        // Only schedule if push notifications are enabled
        guard settings.pushEnabled else { return }

        // Check permission
        let status = await checkPermissionStatus()
        guard status == .authorized else {
            AppLog.debug("⚠️ Notification permission not granted, skipping notification for task \(task.id)")
            return
        }

        // Get the due date/time
        guard let dueDate = task.dueDateTime else {
            AppLog.debug("ℹ️ Task \(task.id) has no due date, skipping notification")
            return
        }

        // Calculate reminder time based on user settings
        let reminderOffset = settings.defaultReminderOffset
        let reminderDate = dueDate.addingTimeInterval(TimeInterval(-reminderOffset.rawValue * 60))

        // Don't schedule notifications in the past
        guard reminderDate > Date() else {
            AppLog.debug("⚠️ Reminder date is in the past for task \(task.id), skipping")
            return
        }

        // Create notification content
        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("notifications.due_soon_title", comment: "")
        content.body = task.title
        content.sound = .default
        // Note: Badge count is managed by BadgeManager based on due/overdue tasks
        // Don't set badge here to avoid overriding the accurate count

        // Add task ID to userInfo for deep linking
        content.userInfo = [
            "taskId": task.id,
            "type": "task_reminder"
        ]

        // Add actions
        content.categoryIdentifier = "TASK_REMINDER"

        // Create trigger (date-based)
        let triggerDate = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: reminderDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerDate, repeats: false)

        // Create request with unique identifier (task ID)
        let request = UNNotificationRequest(
            identifier: "task_\(task.id)",
            content: content,
            trigger: trigger
        )

        // Schedule notification
        try await center.add(request)

        AppLog.debug("✅ Scheduled notification for task '\(task.title)' at \(reminderDate)")
    }

    /// The OS keeps at most this many pending local notifications per app.
    nonisolated static let pendingNotificationLimit = 64

    /// Which of `tasks` get a reminder: incomplete, with a due date whose reminder (`offset`
    /// seconds before it) is still after `now`, capped at the first `pendingNotificationLimit`.
    /// Skipping completed, undated and past tasks before the loop is what keeps a full sync from
    /// making one scheduling round-trip per task (AITD-538: one home, and the test calls it).
    nonisolated static func candidates(from tasks: [Task], offset: TimeInterval, now: Date) -> [Task] {
        Array(tasks
            .lazy
            .filter { !$0.completed }
            .filter {
                guard let due = $0.dueDateTime else { return false }
                return due.addingTimeInterval(-offset) > now
            }
            .prefix(pendingNotificationLimit))
    }

    /// Schedule notifications for multiple tasks.
    ///
    /// Checks permission and pre-filters candidates **once** before the loop so we never
    /// make N async IPC round-trips to the system notification service (one per task).
    /// On a 2407-task sync pass that was 2407 sequential `notificationSettings()` calls
    /// that all returned "not authorized" and logged a warning — blocking @MainActor for
    /// several seconds and causing the app-not-responding hang.
    func scheduleNotifications(for tasks: [Task]) async {
        // Single permission check for the whole batch.
        guard settings.pushEnabled else { return }
        let status = await checkPermissionStatus()
        guard status == .authorized else { return }

        let offsetSeconds = TimeInterval(settings.defaultReminderOffset.rawValue * 60)
        for task in Self.candidates(from: tasks, offset: offsetSeconds, now: Date()) {
            do {
                try await scheduleNotification(for: task)
            } catch {
                AppLog.debug("❌ Failed to schedule notification for task \(task.id): \(error)")
            }
        }
    }

    // MARK: - Cancel Notifications

    /// Cancel notification for a specific task
    func cancelNotification(for taskId: String) async {
        center.removePendingNotificationRequests(withIdentifiers: ["task_\(taskId)"])
        AppLog.debug("🗑️ Cancelled notification for task \(taskId)")
    }

    /// Cancel notifications for multiple tasks
    func cancelNotifications(for taskIds: [String]) async {
        let identifiers = taskIds.map { "task_\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        AppLog.debug("🗑️ Cancelled \(taskIds.count) notifications")
    }

    /// Cancel all pending notifications. Sign-out clears the delivered ones too, through
    /// `LocalNotificationStore`.
    func cancelAllNotifications() async {
        center.removeAllPendingNotificationRequests()
        AppLog.debug("🗑️ Cancelled all pending notifications")
    }

    // MARK: - Snooze

    /// Snooze a notification for specified minutes
    func snoozeNotification(for task: Task, minutes: Int) async throws {
        // Cancel existing notification
        await cancelNotification(for: task.id)

        // Calculate new reminder time
        let snoozeDate = Date().addingTimeInterval(TimeInterval(minutes * 60))

        // Create temporary task with snoozed due date
        var snoozedTask = task
        snoozedTask.dueDateTime = snoozeDate
        snoozedTask.isAllDay = false  // Snoozed tasks have specific times

        // Schedule new notification
        try await scheduleNotification(for: snoozedTask)

        AppLog.debug("⏰ Snoozed task '\(task.title)' for \(minutes) minutes (until \(snoozeDate))")
    }

    // MARK: - Query Notifications

    /// Get all pending notification requests
    func getPendingNotifications() async -> [UNNotificationRequest] {
        return await center.pendingNotificationRequests()
    }

    /// Check if notification exists for task
    func hasNotification(for taskId: String) async -> Bool {
        let pending = await getPendingNotifications()
        return pending.contains { $0.identifier == "task_\(taskId)" }
    }

    // MARK: - Reschedule

    /// Reschedule notification when task due date changes
    func rescheduleNotification(for task: Task) async throws {
        await cancelNotification(for: task.id)
        try await scheduleNotification(for: task)
    }

    /// Reschedule all notifications (useful when settings change)
    func rescheduleAllNotifications(for tasks: [Task]) async {
        await cancelAllNotifications()
        await scheduleNotifications(for: tasks)
    }

    // MARK: - Test Reminder

    /// Schedule a test notification that fires in 5 seconds
    func scheduleTestReminder() async throws {
        // Check permission
        let status = await checkPermissionStatus()
        guard status == .authorized else {
            throw NotificationError.permissionDenied
        }

        // Create notification content
        let content = UNMutableNotificationContent()
        content.title = "Test Reminder"
        content.body = "This is a test notification from \(Brand.appName)"
        content.sound = .default
        // Note: Badge count is managed by BadgeManager based on due/overdue tasks
        // Don't set badge here to avoid overriding the accurate count

        // Add test identifier to userInfo
        content.userInfo = [
            "type": "test_reminder"
        ]

        // Create trigger (5 seconds from now)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)

        // Create request with unique identifier
        let request = UNNotificationRequest(
            identifier: "test_reminder_\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )

        // Schedule notification
        try await center.add(request)

        AppLog.debug("✅ Scheduled test notification (will fire in 5 seconds)")
    }
}

/// The device's local notifications, as sign-out needs them: a reminder, a snooze or a finished
/// timer carries a task's title, waiting or already on the lock screen (ADEV-1655).
protocol LocalNotificationStore: AnyObject {
    func removeAllPendingNotificationRequests()
    func removeAllDeliveredNotifications()
}

extension UNUserNotificationCenter: LocalNotificationStore {}

enum NotificationError: LocalizedError {
    case permissionDenied

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Notification permission not granted. Please enable notifications in Settings."
        }
    }
}

// MARK: - Notification Delegate

/// Handles notification taps and foreground presentation
@MainActor
class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    private override init() {
        super.init()
    }

    /// Handle notification tap (when app is in background/closed)
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        AppLog.debug("🔔 [NotificationDelegate] Notification tapped!")
        AppLog.debug("🔔 [NotificationDelegate] Action identifier: \(response.actionIdentifier)")

        let userInfo = response.notification.request.content.userInfo
        AppLog.debug("🔔 [NotificationDelegate] UserInfo: \(userInfo)")

        // Handle the Complete / Snooze notification actions (previously ignored — the reminder's
        // action buttons did nothing on iOS OR Mac). Task 32c6f756. Falls through to open on tap.
        let taskIdForAction = userInfo["taskId"] as? String
        let action = ReminderAction.route(actionIdentifier: response.actionIdentifier)

        // Tapped or dismissed, a "waiting on you" notification or a chat mention is read, here and on
        // every other device; a tap opens the task itself, not the reminder card, or the list's
        // messages (ADEV-793, ADEV-1698, ADEV-1704).
        if case .open(let subject) = NotificationTapRoute.route(userInfo: userInfo) {
            if action == .open {
                await NotificationsModel.shared.open(subject).value
            } else {
                await NotificationsModel.shared.markRead(subject)
            }
            return
        }

        switch action {
        case .complete:
            if let id = taskIdForAction {
                do { _ = try await TaskService.shared.completeTask(id: id, completed: true) } catch {
                    await AppErrorCenter.shared.report("Complete task", error)
                }
            }
            return
        case .snooze:
            if let id = taskIdForAction {
                var task = TaskService.shared.tasks.first(where: { $0.id == id })
                if task == nil { task = try? await TaskService.shared.fetchTask(id: id) }
                if let task {
                    try? await NotificationManager.shared.snoozeNotification(for: task, minutes: ReminderAction.snoozeMinutes)
                }
            }
            return
        case .dismiss:
            return
        case .open:
            break   // tap on the body → open the task (handled below)
        }

        // Extract task ID for deep linking
        if let taskId = userInfo["taskId"] as? String {
            AppLog.debug("📱 [NotificationDelegate] User tapped notification for task: \(taskId)")
            AppLog.debug("📱 [NotificationDelegate] Posting OpenTask notification to NotificationCenter")

            // Post notification for ReminderPresenter to catch
            NotificationCenter.default.post(
                name: NSNotification.Name("OpenTask"),
                object: nil,
                userInfo: ["taskId": taskId]
            )
            AppLog.debug("✅ [NotificationDelegate] OpenTask notification posted")
        } else if let type = userInfo["type"] as? String, type == "test_reminder" {
            // Handle test notifications - create a test task for demonstration
            AppLog.debug("🧪 [NotificationDelegate] Test notification detected - showing test reminder")
            NotificationCenter.default.post(
                name: NSNotification.Name("OpenTask"),
                object: nil,
                userInfo: ["taskId": "test", "isTestNotification": true]
            )
            AppLog.debug("✅ [NotificationDelegate] Test OpenTask notification posted")
        } else {
            AppLog.debug("⚠️ [NotificationDelegate] No taskId found in notification userInfo")
            AppLog.debug("⚠️ [NotificationDelegate] Cannot show reminder without taskId")
        }
    }

    /// Handle notification when app is in foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Show notification even when app is in foreground
        return [.banner, .sound, .badge]
    }
}

// MARK: - Reminder action routing (pure, testable)

/// Maps a notification `actionIdentifier` to what the app should do. Shared by iOS + Mac so the
/// Complete / Snooze buttons behave identically (Task 32c6f756).
enum ReminderAction: Equatable {
    /// `dismiss`: swiped away or closed, which the OS reports for a category that asks.
    case complete, snooze, dismiss, open

    static let snoozeMinutes = 60

    static func route(actionIdentifier: String) -> ReminderAction {
        switch actionIdentifier {
        case "COMPLETE_ACTION": return .complete
        case "SNOOZE_ACTION":   return .snooze
        case UNNotificationDismissActionIdentifier: return .dismiss
        default:                return .open   // default/tap action + anything unrecognized
        }
    }
}

// MARK: - Notification Categories & Actions

extension NotificationManager {
    /// Register notification categories and actions
    func registerNotificationCategories() {
        let completeAction = UNNotificationAction(
            identifier: "COMPLETE_ACTION",
            title: "Complete",
            options: .foreground
        )

        let snoozeAction = UNNotificationAction(
            identifier: "SNOOZE_ACTION",
            title: NSLocalizedString("timer.snooze_1hour", comment: "Snooze 1 hour"),
            options: []
        )

        let taskReminderCategory = UNNotificationCategory(
            identifier: "TASK_REMINDER",
            actions: [completeAction, snoozeAction],
            intentIdentifiers: [],
            options: .customDismissAction
        )

        center.setNotificationCategories([taskReminderCategory, WaitingOnYouNotifier.category])
        AppLog.debug("✅ Registered notification categories")
    }
}
