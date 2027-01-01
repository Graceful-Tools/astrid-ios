//  NotificationBellTests.swift
//  ADEV-1407: the sidebar's bell and its list of recent notifications, as on web
//  (`components/notification-bell.tsx`, `notification-bell-popover.tsx`).

import AstridCore
import SwiftUI
import XCTest
@testable import Astrid_App

@MainActor
final class NotificationBellTests: XCTestCase {

    // MARK: - The badge

    func testADEV_1407BadgeCountsToNineAndHidesAtZero() {
        XCTAssertNil(NotificationsWording.badge(unread: 0))
        XCTAssertEqual(NotificationsWording.badge(unread: 1), "1")
        XCTAssertEqual(NotificationsWording.badge(unread: 9), "9")
        XCTAssertEqual(NotificationsWording.badge(unread: 10), "9+")
    }

    /// VoiceOver hears the real count, not "9+", and no count when there is nothing unread.
    func testADEV_1407AccessibilityLabelCarriesTheUnreadCount() {
        let title = NSLocalizedString("Notifications", comment: "")
        XCTAssertEqual(NotificationsWording.accessibilityLabel(unread: 0), title)
        XCTAssertEqual(NotificationsWording.accessibilityLabel(unread: 12), "\(title), 12")
    }

    // MARK: - What a row says

    func testADEV_1407EachKindHasItsWords() {
        let keys = ["assigned": "notificationBell.kinds.assigned",
                    "mentioned": "notificationBell.kinds.mentioned",
                    "replied": "notificationBell.kinds.replied",
                    "commented": "notificationBell.kinds.commented",
                    "status_changed": "notificationBell.kinds.statusChanged",
                    "completed": "tasks.completed",
                    "agent_quiet": "notificationBell.kinds.agentQuiet"]
        for (kind, key) in keys {
            let words = NSLocalizedString(key, comment: "")
            XCTAssertNotEqual(words, key, "\(key) has no string")
            XCTAssertEqual(NotificationsWording.kind(kind), words)
        }
    }

    /// A kind a newer server adds still draws, in words rather than as a key.
    func testADEV_1407UnknownKindStillDraws() {
        let words = NotificationsWording.kind("something_newer")
        XCTAssertEqual(words, NSLocalizedString("notificationBell.taskUpdate", comment: ""))
        XCTAssertFalse(words.contains("notificationBell"))
    }

    /// "Comment from Claude", not "Commented".
    func testADEV_1407RowSaysWhoDidIt() {
        let keys = ["assigned": "notification_bell.from.assigned",
                    "mentioned": "notification_bell.from.mentioned",
                    "replied": "notification_bell.from.replied",
                    "commented": "notification_bell.from.commented"]
        for (kind, key) in keys {
            let words = NotificationsWording.headline(item(kind: kind, actorName: "Jon Paris", title: "Book flights"))
            XCTAssertEqual(words, String(format: NSLocalizedString(key, comment: ""), "Jon Paris"))
            XCTAssertTrue(words.contains("Jon Paris"), "\(kind): \(words)")
        }
    }

    /// Nobody to name, or a kind that does not say who: the plain words stay.
    func testADEV_1407RowKeepsItsPlainWordsWithoutAName() {
        for kind in ["assigned", "mentioned", "replied", "commented"] {
            for name in [nil, ""] {
                XCTAssertEqual(NotificationsWording.headline(item(kind: kind, actorName: name, title: "Book flights")),
                               NotificationsWording.kind(kind))
            }
        }
        for kind in ["status_changed", "completed", "agent_quiet", "something_newer"] {
            XCTAssertEqual(NotificationsWording.headline(item(kind: kind, actorName: "Claude", title: "Book flights")),
                           NotificationsWording.kind(kind))
        }
    }

    func testADEV_1407EveryLanguageNamesWhoDidIt() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        XCTAssertGreaterThanOrEqual(languages.count, 12)
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for kind in ["assigned", "mentioned", "replied", "commented"] {
                let words = bundle.localizedString(forKey: "notification_bell.from.\(kind)", value: nil, table: nil)
                XCTAssertTrue(String(format: words, "Claude").contains("Claude"), "\(language) \(kind): \(words)")
            }
        }
    }

    func testADEV_1407RowNamesTheTask() {
        XCTAssertEqual(NotificationsWording.task(item(identifier: "AST-142", title: "Book flights")),
                       "AST-142 · Book flights")
        XCTAssertEqual(NotificationsWording.task(item(identifier: nil, title: "Book flights")), "Book flights")
        XCTAssertEqual(NotificationsWording.task(item(identifier: nil, title: nil)),
                       NSLocalizedString("notificationBell.taskUpdate", comment: ""))
    }

    // MARK: - What a tap opens

    func testADEV_1407TapOpensTheTaskAndNothingWhenItIsGone() {
        let none = { (_: String) in false }
        XCTAssertEqual(item(taskId: "t1", title: "Book flights").subjectToOpen(hasMessages: none), .task("t1"))
        XCTAssertNil(item(taskId: "t1", title: nil).subjectToOpen(hasMessages: none), "the task is gone")
        XCTAssertNil(item(taskId: nil, title: nil).subjectToOpen(hasMessages: none))
    }

    // MARK: - A mention in a list's messages (ADEV-1704)

    private func mention(_ id: String, in channelId: String, listId: String? = "l1") -> InboxNotification {
        InboxNotification(id: id, kind: "mentioned", taskId: nil, taskTitle: nil, taskIdentifier: nil, isRead: false,
                          createdAt: nil, chatChannelId: channelId, chatMessageId: "m-\(id)", chatListId: listId)
    }

    func test_adev1704_openingAChatMentionOpensItsMessagesAndClearsThatChatOnly() async throws {
        let lists = ListService.shared.lists, user = AuthManager.shared.currentUser
        ListService.shared.lists = [TaskList(id: "l1", name: "Trips", ownerId: "u1")]
        AuthManager.shared.currentUser = User(id: "u1", email: "a@example.com")
        defer {
            ListService.shared.lists = lists
            AuthManager.shared.currentUser = user
            ListPresenter.shared.clearNavigation()
            ListPresenter.shared.selectionChanged(to: nil)
        }
        let source = FakeSource(inbox: NotificationInbox(unreadCount: 4, notifications: [
            mention("n1", in: "c1"), mention("n2", in: "c2"), mention("n3", in: "c1"),
            item(id: "n4", taskId: "c1", title: "A task"),
        ]))
        let model = NotificationsModel(source: source.source)
        await model.load()

        let subject = try XCTUnwrap(model.items[0].subjectToOpen(hasMessages: { $0 == "l1" }), "the row opens nothing")
        await model.open(subject).value

        XCTAssertEqual(ListPresenter.shared.messagesListId, "l1")
        XCTAssertEqual(source.markedSubjects, [.chat(channelId: "c1", listId: "l1")])
        XCTAssertEqual(model.items.filter { !$0.isRead }.map(\.id), ["n2", "n4"])
        XCTAssertEqual(model.unreadCount, 2)
    }

    func test_adev1704_aChatWithNoListLeftOpensNothing() {
        XCTAssertNil(mention("n1", in: "c1").subjectToOpen(hasMessages: { _ in false }))
        XCTAssertNil(mention("n1", in: "c1", listId: nil).subjectToOpen(hasMessages: { _ in true }))

        let yours = [TaskList(id: "l1", name: "Trips", ownerId: "u1")]
        XCTAssertTrue(MessagesOpening.isPossible(listId: "l1", lists: yours, userId: "u1"))
        XCTAssertFalse(MessagesOpening.isPossible(listId: "gone", lists: yours, userId: "u1"))
    }

    /// The command the core takes, by the chat's channel.
    func test_adev1704_theCoreIsToldWhichChat() throws {
        func json(_ subject: NotificationSubject) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(subject.markReadCommand)) as? NSDictionary)
        }
        XCTAssertEqual(try json(.chat(channelId: "c1", listId: "l1")),
                       ["kind": "markChatNotificationsRead", "channelIds": ["c1"]])
        XCTAssertEqual(try json(.task("t1")), ["kind": "markTaskNotificationsRead", "taskIds": ["t1"]])
    }

    func test_adev1704_readsTheCoresChatRow() throws {
        let json = """
        {"unreadCount": 2, "notifications": [
          {"id": "n1", "kind": "mentioned", "taskId": null, "taskTitle": null, "taskIdentifier": null, "isRead": false,
           "createdAt": null, "chatChannelId": "c1", "chatMessageId": "m1", "chatListId": "l1"},
          {"id": "n2", "kind": "commented", "taskId": "t1", "taskTitle": "A", "taskIdentifier": null, "isRead": false,
           "createdAt": null, "chatChannelId": null, "chatMessageId": null, "chatListId": null}]}
        """
        let rows = try JSONDecoder().decode(NotificationInbox.self, from: Data(json.utf8)).notifications
        XCTAssertEqual(rows.map(\.subject), [.chat(channelId: "c1", listId: "l1"), .task("t1")])
        XCTAssertEqual(rows[0].chatMessageId, "m1")
    }

    /// Held while its list is the selected one, whatever view asks for it; another selection ends it.
    func test_adev1704_theRequestLastsAsLongAsItsList() {
        let presenter = ListPresenter.shared
        defer { presenter.clearNavigation() }
        presenter.showMessages(listId: "l1")
        XCTAssertEqual(presenter.listIdToShow, "l1")
        XCTAssertFalse(presenter.isShowingFeaturedList)
        presenter.selectionChanged(to: "l1")
        XCTAssertEqual(presenter.messagesListId, "l1")
        presenter.selectionChanged(to: "my-tasks")
        XCTAssertNil(presenter.messagesListId)
    }

    /// Settings and the profile have no task stack on iPhone, so a task opened over them would
    /// never appear.
    func testADEV_1407OpeningATaskLeavesSettingsAndTheProfile() {
        XCTAssertEqual(TaskPresenter.selection(toShowTaskFrom: "settings"), "my-tasks")
        XCTAssertEqual(TaskPresenter.selection(toShowTaskFrom: "profile"), "my-tasks")
        XCTAssertEqual(TaskPresenter.selection(toShowTaskFrom: "list-1"), "list-1")
        XCTAssertNil(TaskPresenter.selection(toShowTaskFrom: nil))
    }

    // MARK: - The core's answer

    func testADEV_1407ReadsTheCoresInbox() throws {
        let json = """
        {"unreadCount": 2, "notifications": [
          {"id": "n1", "kind": "assigned", "labelKey": "notification.assigned", "actorName": "Claude", "taskId": "t1",
           "taskTitle": "Book flights", "taskIdentifier": "AST-142", "taskCompleted": false,
           "isRead": false, "createdAt": "2026-09-07T11:00:00.000Z"},
          {"id": "n2", "kind": "something_newer", "labelKey": "notification.something_newer",
           "actorName": null, "taskId": null, "taskTitle": null, "taskIdentifier": null, "taskCompleted": false,
           "isRead": true, "createdAt": null}]}
        """
        let inbox = try JSONDecoder().decode(NotificationInbox.self, from: Data(json.utf8))
        XCTAssertEqual(inbox.unreadCount, 2)
        XCTAssertEqual(inbox.notifications.map(\.id), ["n1", "n2"])
        XCTAssertEqual(inbox.notifications[0].taskIdentifier, "AST-142")
        XCTAssertEqual(inbox.notifications.map(\.actorName), ["Claude", nil])
        XCTAssertNotNil(NotificationsWording.when(inbox.notifications[0]))
        XCTAssertNil(NotificationsWording.when(inbox.notifications[1]))
    }

    func testADEV_1407TheCoresChangeReachesTheBell() {
        XCTAssertEqual(AppCore.audiences(for: .notifications), [.notifications])
    }

    // MARK: - The model

    func testADEV_1407LoadsAndShowsTheLatestTwenty() async {
        let source = FakeSource(inbox: inbox(unread: 30, rows: 50))
        let model = NotificationsModel(source: source.source)
        await model.load()
        XCTAssertEqual(model.unreadCount, 30, "the server's count, not the rows'")
        XCTAssertEqual(model.items.count, 20)
        XCTAssertFalse(model.isLoading)
    }

    func testADEV_1407MarkAllReadClearsTheBadge() async {
        let source = FakeSource(inbox: inbox(unread: 2, rows: 2))
        let model = NotificationsModel(source: source.source)
        await model.load()
        await model.markAllRead()
        XCTAssertEqual(source.marked, 1)
        XCTAssertEqual(model.unreadCount, 0)
        XCTAssertTrue(model.items.allSatisfy(\.isRead))
    }

    func testADEV_1407MarkAllReadWithNothingUnreadSendsNothing() async {
        let source = FakeSource(inbox: inbox(unread: 0, rows: 1))
        let model = NotificationsModel(source: source.source)
        await model.load()
        await model.markAllRead()
        XCTAssertEqual(source.marked, 0)
    }

    /// The server did not take it: the badge comes back and the list says so.
    func testADEV_1407RefusedMarkAllReadPutsTheBadgeBack() async {
        let source = FakeSource(inbox: inbox(unread: 2, rows: 2))
        let model = NotificationsModel(source: source.source)
        await model.load()
        source.fails = true
        await model.markAllRead()
        XCTAssertEqual(model.unreadCount, 2)
        XCTAssertEqual(model.errorMessage, NSLocalizedString("notificationBell.updateFailed", comment: ""))
    }

    func testADEV_1407FailedLoadSaysSoOnlyWithNothingToShow() async {
        let source = FakeSource(inbox: inbox(unread: 1, rows: 1))
        source.fails = true
        let empty = NotificationsModel(source: source.source)
        await empty.load()
        XCTAssertEqual(empty.errorMessage, NSLocalizedString("notificationBell.loadFailed", comment: ""))

        // Offline, the last inbox the core kept is still worth reading.
        source.cached = source.inbox
        let kept = NotificationsModel(source: source.source)
        await kept.load()
        XCTAssertNil(kept.errorMessage)
        XCTAssertEqual(kept.unreadCount, 1)
    }

    /// Signed out while a load was on its way: the last person's rows must not land.
    func testADEV_1407SignOutClearsAndDropsALateAnswer() async {
        let source = FakeSource(inbox: inbox(unread: 2, rows: 2))
        let model = NotificationsModel(source: source.source)
        await model.load()
        model.clear()
        XCTAssertEqual(model.unreadCount, 0)
        XCTAssertTrue(model.items.isEmpty)

        source.beforeAnswer = { model.clear() }
        await model.load()
        XCTAssertEqual(model.unreadCount, 0)
        XCTAssertTrue(model.items.isEmpty)
    }

    // MARK: - One notification everywhere (ADEV-1698)

    /// The server's words are drawn as sent; an older server's row keeps the app's.
    func testADEV_1698RowDrawsTheServersWords() throws {
        let json = """
        {"unreadCount": 2, "notifications": [
          {"id": "n1", "kind": "assigned", "actorName": "Claude", "title": "Claude is waiting on you",
           "body": "\\"Which city?\\" in AST-142 · Book flights", "taskId": "t1", "taskTitle": "Book flights",
           "taskIdentifier": "AST-142", "isRead": false, "createdAt": "2026-09-07T11:00:00.000Z"},
          {"id": "n2", "kind": "status_changed", "title": null, "body": null, "taskId": "t1",
           "taskTitle": "Book flights", "taskIdentifier": "AST-142", "isRead": false, "createdAt": null}]}
        """
        let rows = try JSONDecoder().decode(NotificationInbox.self, from: Data(json.utf8)).notifications
        XCTAssertEqual(NotificationsWording.headline(rows[0]), "Claude is waiting on you")
        XCTAssertEqual(NotificationsWording.detail(rows[0]), "\"Which city?\" in AST-142 · Book flights")
        XCTAssertEqual(NotificationsWording.headline(rows[1]), NotificationsWording.kind("status_changed"))
        XCTAssertEqual(NotificationsWording.detail(rows[1]), "AST-142 · Book flights")
    }

    /// Opening a row reads everything about its task, and nothing else.
    func testADEV_1698ReadingATaskClearsItsRowsAndTellsTheServer() async {
        let source = FakeSource(inbox: NotificationInbox(unreadCount: 30, notifications: [
            item(id: "n1", taskId: "t1", title: "A"), item(id: "n2", taskId: "t2", title: "B"),
            item(id: "n3", taskId: "t1", title: "A"), item(id: "n4", isRead: true, taskId: "t1", title: "A"),
        ]))
        var heard: [NotificationInbox] = []
        let model = NotificationsModel(source: source.source, onInbox: { heard.append($0) })
        await model.load()
        await model.markRead(.task("t1"))
        XCTAssertEqual(source.markedSubjects, [.task("t1")])
        XCTAssertEqual(model.unreadCount, 28)
        XCTAssertEqual(model.items.filter { !$0.isRead }.map(\.id), ["n2"])
        XCTAssertEqual(heard.last, source.inbox, "the OS notifications follow the same answer")
    }

    /// An OS notification can be tapped before this device has its row: the server still hears.
    func testADEV_1698ReadingATaskNotInTheListStillTellsTheServer() async {
        let source = FakeSource(inbox: NotificationInbox())
        await NotificationsModel(source: source.source).markRead(.task("t9"))
        XCTAssertEqual(source.markedSubjects, [.task("t9")])
    }

    /// Nobody pressed a button that says "mark read", so a refusal is put back without a message.
    func testADEV_1698RefusedReadPutsTheRowBackQuietly() async {
        let source = FakeSource(inbox: inbox(unread: 2, rows: 2))
        let model = NotificationsModel(source: source.source)
        await model.load()
        source.fails = true
        await model.markRead(.task("t1"))
        XCTAssertEqual(model.unreadCount, 2)
        XCTAssertNil(model.errorMessage)
        source.fails = false
        await model.markRead(.task("t1"))
        XCTAssertEqual(model.unreadCount, 0, "and the next one works")
    }

    /// Without a server there is nothing to notify about, so there is no bell.
    func testADEV_1407NoBellSignedOutOrLocalOnly() {
        XCTAssertTrue(NotificationsModel.isOffered(userId: "u1", isLocalOnly: false))
        XCTAssertFalse(NotificationsModel.isOffered(userId: nil, isLocalOnly: false))
        XCTAssertFalse(NotificationsModel.isOffered(userId: "u1", isLocalOnly: true))
    }

    /// The bell is at the top of the window, so the list goes below it. On iOS the edge is the
    /// popover's own, the one its arrow is on.
    func testADEV_1407ListOpensBelowTheBell() {
        XCTAssertEqual(NotificationBell.opensBelow, .top)
    }

    func testADEV_1407StandInRowsAreForUITestsOnly() {
        XCTAssertEqual(UITestSession.notificationsTaskId(arguments: ["-uiTesting", "-uiTestNotifications", "t1"]), "t1")
        XCTAssertNil(UITestSession.notificationsTaskId(arguments: ["-uiTestNotifications", "t1"]))
        XCTAssertNil(UITestSession.notificationsTaskId(arguments: ["-uiTesting", "-uiTestNotifications"]))
        XCTAssertEqual(UITestSession.notificationsChatListId(
            arguments: ["-uiTesting", "-uiTestNotificationsChat", "l1"]), "l1")
        XCTAssertNil(UITestSession.notificationsChatListId(arguments: ["-uiTestNotificationsChat", "l1"]))
    }

    // MARK: - What is drawn

    /// The bell is the same size as the search button beside it, whatever each symbol measures.
    func testADEV_1407BellAndSearchAreTheSameSize() throws {
        let bell = try XCTUnwrap(ImageRenderer(content: SidebarHeaderIcon(systemName: "bell", color: .black)).uiImage)
        let search = try XCTUnwrap(ImageRenderer(
            content: SidebarHeaderIcon(systemName: "magnifyingglass", color: .black)).uiImage)
        XCTAssertEqual(bell.size, search.size)
    }

    /// Read like a comment on a task: its text size, the time on a line of its own, room around
    /// them, and a long title given a second line instead of being cut off beside the time.
    func testADEV_1407RowsHaveACommentsTextAndRoom() throws {
        func height(_ view: some View) throws -> CGFloat {
            try XCTUnwrap(ImageRenderer(content: view.frame(width: NotificationListContent.width)).uiImage).size.height
        }
        let line = try height(Text(verbatim: "Commented").font(Theme.Typography.body()))
        let small = try height(Text(verbatim: "Commented").font(Theme.Typography.caption1()))
        let short = try height(NotificationRow(item: item(identifier: "AST-1", title: "Book flights")))
        XCTAssertGreaterThanOrEqual(short, 2 * line + small + 2 * Theme.spacing16)

        let long = try height(NotificationRow(item: item(
            identifier: "AST-9", title: "A title long enough that it does not fit on one line of the list")))
        XCTAssertEqual(long, short + line, accuracy: 2)
    }

    /// Pictures of the header and the list, kept with the run.
    func testADEV_1407Pictures() async throws {
        let previous = AuthManager.shared.currentUser
        AuthManager.shared.currentUser = User(id: "u1", email: "a@example.com")
        defer { AuthManager.shared.currentUser = previous }

        let palette = AstridTokens.light
        for unread in [0, 3, 12] {
            let model = NotificationsModel(source: FakeSource(inbox: inbox(unread: unread, rows: 1)).source)
            await model.load()
            attach(SidebarBrandHeader(primary: palette.textPrimary, muted: palette.textMuted,
                                      isSearchActive: false, notifications: model, onSearch: {})
                .frame(width: 320).padding().background(palette.bgPrimary), name: "header-\(unread)")
        }

        let rows = NotificationInbox(unreadCount: 2, notifications: [
            item(id: "n1", kind: "commented", actorName: "Claude", identifier: "AST-142", title: "Book flights"),
            item(id: "n4", kind: "mentioned", actorName: "Someone Whose Name Is Long Enough To Wrap",
                 title: "Book flights"),
            item(id: "n2", kind: "agent_quiet", identifier: "AST-9",
                 title: "A title long enough that it has to end in an ellipsis on one line"),
            item(id: "n3", kind: "something_newer", isRead: true, taskId: nil, title: nil),
        ])
        for (name, inbox) in [("list", rows), ("empty", NotificationInbox())] {
            let model = NotificationsModel(source: FakeSource(inbox: inbox).source)
            await model.load()
            attach(NotificationListContent(model: model, onOpen: { _ in })
                .frame(width: NotificationListContent.width).background(palette.bgPrimary), name: name)
        }
    }

    private func attach(_ view: some View, name: String) {
        // Hosted, not ImageRenderer, which leaves a scroll view's rows out.
        let host = UIHostingController(rootView: view.ignoresSafeArea())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 400))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let picture = XCTAttachment(image: image)
        picture.name = "ADEV-1407-\(name)"
        picture.lifetime = .keepAlways
        add(picture)
    }

    // MARK: - Fixtures

    private func item(id: String = "n", kind: String = "assigned", actorName: String? = nil, isRead: Bool = false,
                      taskId: String? = "t1", identifier: String? = nil, title: String?) -> InboxNotification {
        InboxNotification(id: id, kind: kind, actorName: actorName, taskId: taskId, taskTitle: title, taskIdentifier: identifier,
                          isRead: isRead, createdAt: "2026-09-07T11:00:00Z")
    }

    private func inbox(unread: Int, rows: Int) -> NotificationInbox {
        NotificationInbox(unreadCount: unread, notifications: (0..<rows).map {
            item(id: "n\($0)", isRead: $0 >= unread, title: "Task \($0)")
        })
    }
}

/// Stands in for astrid-core.
@MainActor
private final class FakeSource {
    var inbox: NotificationInbox
    var cached = NotificationInbox()
    var fails = false
    var marked = 0
    var markedSubjects: [NotificationSubject] = []
    var beforeAnswer: () -> Void = {}

    init(inbox: NotificationInbox) { self.inbox = inbox }

    var source: NotificationsModel.Source {
        NotificationsModel.Source(
            cached: { self.cached },
            refresh: {
                self.beforeAnswer()
                if self.fails { throw URLError(.notConnectedToInternet) }
                return self.inbox
            },
            markAllRead: {
                self.marked += 1
                if self.fails { throw URLError(.notConnectedToInternet) }
                self.inbox = NotificationInbox(unreadCount: 0, notifications: self.inbox.notifications.map {
                    var read = $0
                    read.isRead = true
                    return read
                })
                return self.inbox
            },
            markRead: { subject in
                self.markedSubjects.append(subject)
                if self.fails { throw URLError(.badServerResponse) }
                self.inbox = self.inbox.read(where: subject.covers)
                return self.inbox
            })
    }
}
