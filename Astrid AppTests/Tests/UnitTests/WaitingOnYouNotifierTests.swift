//  WaitingOnYouNotifierTests.swift
//  ADEV-793: when a task starts waiting on the signed-in person (an agent's question, a stalled
//  agent, a wake cap), the app posts one local notification for it and a tap opens the task.

import XCTest
@testable import Astrid_App

@MainActor
final class WaitingOnYouNotifierTests: XCTestCase {
    private let handedBackAt = Date(timeIntervalSince1970: 1_796_040_000)

    private func task(_ id: String, reason: String? = "agent_question", at: Date? = nil,
                      assignee: String? = "me", role: String? = nil, completed: Bool = false) -> Task {
        var t = Task(id: id, title: "Title \(id)", completed: completed)
        t.assigneeId = assignee
        t.statusRole = role
        t.attentionReason = reason
        t.attentionAt = at ?? handedBackAt
        return t
    }

    func testADEV793_onlyOpenCardsWaitingOnTheViewerCount() {
        let tasks = [
            task("question"),
            task("stalled", reason: "agent_stalled"),
            task("capped", reason: "agent_wake_capped", role: "ready"),
            task("someoneElse", assignee: "other"),
            task("doing", role: "doing"),
            task("done", completed: true),
            task("plain", reason: nil),
        ]
        let ids = WaitingOnYouNotifier.waiting(in: tasks, viewerId: "me").map(\.task.id)
        XCTAssertEqual(ids, ["question", "stalled", "capped"])
        XCTAssertTrue(WaitingOnYouNotifier.waiting(in: tasks, viewerId: nil).isEmpty)
    }

    func testADEV793_theFirstPassOnlyRecordsWhatIsAlreadyWaiting() {
        let plan = WaitingOnYouNotifier.plan(tasks: [task("old")], viewerId: "me", seen: nil)
        XCTAssertTrue(plan.notify.isEmpty, "installing the build must not fire one per old card")
        XCTAssertEqual(plan.seen.count, 1)
    }

    func testADEV793_aNewHandbackNotifiesOnceAndAgainWhenHandedBackLater() {
        let first = WaitingOnYouNotifier.plan(tasks: [], viewerId: "me", seen: nil)
        let asked = WaitingOnYouNotifier.plan(tasks: [task("a")], viewerId: "me", seen: first.seen)
        XCTAssertEqual(asked.notify.map(\.task.id), ["a"])

        let again = WaitingOnYouNotifier.plan(tasks: [task("a")], viewerId: "me", seen: asked.seen)
        XCTAssertTrue(again.notify.isEmpty, "the same question notifies once")

        let later = task("a", at: handedBackAt.addingTimeInterval(3600))
        let reasked = WaitingOnYouNotifier.plan(tasks: [later], viewerId: "me", seen: again.seen)
        XCTAssertEqual(reasked.notify.map(\.task.id), ["a"], "a second handback is a new question")
    }

    func testADEV793_answeredCardsLeaveTheSeenSet() {
        let seen = WaitingOnYouNotifier.plan(tasks: [task("a"), task("b")], viewerId: "me", seen: nil).seen
        let next = WaitingOnYouNotifier.plan(tasks: [task("a")], viewerId: "me", seen: seen)
        XCTAssertEqual(next.seen.count, 1, "the set stays as small as the cards still waiting")
    }

    func testADEV793_theNotificationSaysWhyAndOpensTheTask() {
        let item = WaitingOnYouNotifier.waiting(in: [task("a")], viewerId: "me")[0]
        let content = WaitingOnYouNotifier.content(for: item)
        XCTAssertEqual(content.title, "Waiting on you")
        XCTAssertEqual(content.subtitle, "New question")
        XCTAssertEqual(content.body, "Title a")
        XCTAssertEqual(content.userInfo["taskId"] as? String, "a")
        XCTAssertEqual(content.userInfo["type"] as? String, WaitingOnYouNotifier.notificationType)

        let stalled = WaitingOnYouNotifier.waiting(in: [task("s", reason: "agent_stalled")], viewerId: "me")[0]
        XCTAssertEqual(WaitingOnYouNotifier.content(for: stalled).subtitle, "Agent left task unfinished")
    }

    func testADEV793_aWaitingOnYouTapOpensTheTaskRatherThanTheReminder() {
        XCTAssertEqual(NotificationTapRoute.route(userInfo: ["taskId": "a", "type": WaitingOnYouNotifier.notificationType]),
                       .open(.task("a")))
        XCTAssertEqual(NotificationTapRoute.route(userInfo: ["taskId": "a", "type": "task_reminder"]),
                       .reminder("a"))
    }

    // MARK: - ADEV-1698: one notification with the task's bell row

    private func row(_ taskId: String = "a", read: Bool, minutesAfter: Double = 0) -> InboxNotification {
        InboxNotification(id: UUID().uuidString, kind: "assigned", title: "Claude is waiting on you",
                          body: "\"Which city?\" in Title a", taskId: taskId, taskTitle: "Title a", taskIdentifier: nil,
                          isRead: read,
                          createdAt: handedBackAt.addingTimeInterval(minutesAfter * 60).ISO8601Format())
    }

    private func isRead(_ rows: [InboxNotification]) -> Bool {
        let item = WaitingOnYouNotifier.waiting(in: [task("a")], viewerId: "me")[0]
        return WaitingOnYouNotifier.isRead(userInfo: WaitingOnYouNotifier.content(for: item).userInfo,
                                           in: NotificationInbox(notifications: rows))
    }

    func testADEV1698_itSaysWhatItsBellRowSays() {
        let item = WaitingOnYouNotifier.waiting(in: [task("a")], viewerId: "me")[0]
        let content = WaitingOnYouNotifier.content(for: item, row: row(read: false))
        XCTAssertEqual(content.title, "Claude is waiting on you")
        XCTAssertEqual(content.subtitle, "")
        XCTAssertEqual(content.body, "\"Which city?\" in Title a")
    }

    func testADEV1698_readElsewhereTakesItDown() {
        XCTAssertTrue(isRead([row(read: true)]))
        XCTAssertFalse(isRead([row(read: false)]))
        XCTAssertFalse(isRead([row(read: false, minutesAfter: 5), row(read: true)]), "something newer is unread")
        XCTAssertFalse(isRead([row("b", read: true)]), "another task")
        XCTAssertFalse(isRead([]), "the inbox says nothing about it")
    }

    /// A second question, and the inbox still holds only the first one's row, read last week.
    func testADEV1698_anOldReadRowDoesNotTakeDownANewQuestion() {
        XCTAssertFalse(isRead([row(read: true, minutesAfter: -60)]))
    }

    func testADEV1698_aDueReminderIsNeverTakenDown() {
        let reminder: [AnyHashable: Any] = ["taskId": "a", "type": "task_reminder",
                                            "since": handedBackAt.timeIntervalSince1970]
        XCTAssertFalse(WaitingOnYouNotifier.isRead(userInfo: reminder,
                                                   in: NotificationInbox(notifications: [row(read: true)])))
    }

    // MARK: - ADEV-1704: the server's push for a mention in a list's messages

    private let mention: [AnyHashable: Any] = ["action": "chat_mention", "channelId": "c1", "messageId": "m1",
                                               "listId": "l1", "url": "/lists/l1?messages=1"]

    private func chatRow(_ messageId: String, in channelId: String = "c1", read: Bool) -> InboxNotification {
        InboxNotification(id: messageId, kind: "mentioned", taskId: nil, taskTitle: nil, taskIdentifier: nil,
                          isRead: read, createdAt: nil, chatChannelId: channelId, chatMessageId: messageId,
                          chatListId: "l1")
    }

    func test_adev1704_aChatMentionTapOpensItsListsMessages() {
        XCTAssertEqual(NotificationTapRoute.route(userInfo: mention), .open(.chat(channelId: "c1", listId: "l1")))
        XCTAssertEqual(NotificationTapRoute.route(userInfo: ["action": "chat_mention", "channelId": "c1",
                                                             "listId": NSNull()]),
                       .open(.chat(channelId: "c1", listId: nil)), "read, with nothing to open")
        XCTAssertNil(NotificationTapRoute.route(userInfo: ["action": "chat_mention"]))
    }

    func test_adev1704_aChatReadElsewhereTakesItsNotificationDown() {
        func isRead(_ rows: [InboxNotification]) -> Bool {
            WaitingOnYouNotifier.isRead(userInfo: mention, in: NotificationInbox(notifications: rows))
        }
        XCTAssertTrue(isRead([chatRow("m1", read: true), chatRow("m9", in: "c2", read: false)]))
        XCTAssertFalse(isRead([chatRow("m1", read: false)]))
        XCTAssertFalse(isRead([chatRow("m2", read: false), chatRow("m1", read: true)]), "a newer mention is unread")
        XCTAssertFalse(isRead([chatRow("m0", read: true)]), "the inbox has not caught up with this one")
        XCTAssertFalse(isRead([chatRow("m1", in: "c2", read: true)]), "another chat")
    }

    // MARK: - ADEV-1745: the server's push for the same question

    func testADEV1745_whereThePushArrivesNothingIsPostedAndTheQuestionStillCounts() {
        let plan = WaitingOnYouNotifier.plan(tasks: [task("a")], viewerId: "me", seen: [], pushed: true)
        XCTAssertTrue(plan.notify.isEmpty)
        XCTAssertEqual(plan.seen.count, 1, "so it is not posted later, when pushes stop")
    }

    func testADEV1745_anAnsweredQuestionComesDown() {
        let seen = WaitingOnYouNotifier.plan(tasks: [task("a"), task("b"), task("c")], viewerId: "me", seen: nil).seen
        let later = task("b", at: handedBackAt.addingTimeInterval(3600))
        let plan = WaitingOnYouNotifier.plan(tasks: [task("a", reason: nil), later], viewerId: "me", seen: seen)
        XCTAssertEqual(plan.answered, ["a"], "b asks again, and c is only missing from this read")

        XCTAssertTrue(WaitingOnYouNotifier.isAbout(["a"], userInfo: ["action": "waiting_on_you", "taskId": "a"]))
        XCTAssertFalse(WaitingOnYouNotifier.isAbout(["a"], userInfo: ["type": "task_reminder", "taskId": "a"]))
    }

    func testADEV1745_aPushReadElsewhereComesDown() {
        func isRead(_ rows: [InboxNotification]) -> Bool {
            WaitingOnYouNotifier.isRead(userInfo: ["action": "waiting_on_you", "taskId": "a"],
                                        deliveredAt: handedBackAt.addingTimeInterval(20),
                                        in: NotificationInbox(notifications: rows))
        }
        XCTAssertTrue(isRead([row(read: true)]))
        XCTAssertFalse(isRead([row(read: false)]))
        XCTAssertFalse(isRead([row(read: true, minutesAfter: -60)]), "an older question's row")
    }

    func testADEV1698_theOSReportsItsDismissal() {
        let item = WaitingOnYouNotifier.waiting(in: [task("a")], viewerId: "me")[0]
        XCTAssertEqual(WaitingOnYouNotifier.content(for: item).categoryIdentifier,
                       WaitingOnYouNotifier.category.identifier)
        XCTAssertTrue(WaitingOnYouNotifier.category.options.contains(.customDismissAction))
        XCTAssertEqual(ReminderAction.route(actionIdentifier: UNNotificationDismissActionIdentifier), .dismiss)
    }
}
