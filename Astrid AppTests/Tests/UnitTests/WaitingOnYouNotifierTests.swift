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
        XCTAssertEqual(WaitingOnYouNotifier.content(for: stalled).subtitle, "Agent stopped without finishing")
    }

    func testADEV793_aWaitingOnYouTapOpensTheTaskRatherThanTheReminder() {
        XCTAssertEqual(NotificationTapRoute.route(userInfo: ["taskId": "a", "type": WaitingOnYouNotifier.notificationType]),
                       .openTask("a"))
        XCTAssertEqual(NotificationTapRoute.route(userInfo: ["taskId": "a", "type": "task_reminder"]),
                       .reminder("a"))
    }
}
