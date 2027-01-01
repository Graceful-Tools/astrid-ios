//  SharedTaskInboxTests.swift
//  The app's half of a share (AITD-542): what the extension queued in the App Group becomes a task
//  through TaskService — a create in the core's journal — and leaves the queue.

import XCTest
import AstridCore
@testable import Astrid_App

@MainActor
final class SharedTaskInboxTests: XCTestCase {
    private struct Stats: Decodable { let pending: Int; let running: Int }

    private var container: URL!
    private var shares: ShareDataManager!

    override func setUpWithError() throws {
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedTaskInboxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        shares = ShareDataManager(containerURL: container)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: container)
    }

    func testAQueuedShareBecomesAJournaledCreateAndLeavesTheQueue_AITD542() async throws {
        let core = try CoreSearchFixture.session(seeding: [])
        let service = TaskService(core: core)
        let title = "Shared \(UUID().uuidString)"
        try shares.saveSharedTask(SharedTaskData(title: title, description: "https://example.com", priority: 1))

        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil },
                                    upload: { _, _, _, _ in XCTFail("no file, no upload") })
        let created = await inbox.drain()

        XCTAssertEqual(created, 1)
        let task = try XCTUnwrap(service.tasks.first { $0.title == title }, "the share is a task")
        XCTAssertEqual(task.description, "https://example.com")
        XCTAssertEqual(task.priority.rawValue, 1)
        let stats = try await core.run(CoreCommand(kind: "outboxStats"), as: Stats.self)
        XCTAssertGreaterThan(stats.pending + stats.running, 0, "the create is journaled for the server")
        XCTAssertEqual(try shares.loadPendingTasks().count, 0, "a consumed share leaves the queue")
    }

    func testAnAttachedFileIsUploadedToTheNewTask_AITD542() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let fileURL = container.appendingPathComponent("shared_files/a.jpg")
        try shares.saveSharedTask(SharedTaskData(title: "With a photo", fileURL: fileURL,
                                                 fileName: "a.jpg", mimeType: "image/jpeg", fileSize: 4))
        var uploads: [(URL, String, String, String)] = []
        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil },
                                    upload: { uploads.append(($0, $1, $2, $3)) })

        await inbox.drain()

        let task = try XCTUnwrap(service.tasks.first { $0.title == "With a photo" })
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual(uploads.first?.0, fileURL)
        XCTAssertEqual(uploads.first?.1, "a.jpg")
        XCTAssertEqual(uploads.first?.2, "image/jpeg")
        XCTAssertEqual(uploads.first?.3, task.id, "the file goes to the task the share became")
        XCTAssertEqual(try shares.loadPendingTasks().count, 0)
    }

    /// A share whose upload fails stays queued, failed with its reason — not silently dropped,
    /// and not re-created as a second task on the next launch.
    func testAFailedShareStaysQueuedAndIsNotCreatedTwice_AITD542() async throws {
        struct Offline: LocalizedError { var errorDescription: String? { "offline" } }
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        try shares.saveSharedTask(SharedTaskData(title: "Upload fails", fileURL: container,
                                                 fileName: "a.jpg", mimeType: "image/jpeg"))
        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil },
                                    upload: { _, _, _, _ in throw Offline() })

        let first = await inbox.drain()
        let second = await inbox.drain()

        XCTAssertEqual(first + second, 0)
        let queued = try shares.loadPendingTasks()
        XCTAssertEqual(queued.map(\.status), [.failed])
        XCTAssertEqual(queued.first?.errorMessage, "offline")
        XCTAssertEqual(service.tasks.filter { $0.title == "Upload fails" }.count, 1)
    }

    /// ADEV-962: the share's List and Due rows reach the task — the list picked, and the day as an
    /// all-day due date.
    func testADEV962_aShareKeepsItsPickedListAndDueDay() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 15)))
        try shares.saveSharedTask(SharedTaskData(title: "Dated share", listId: "list-a", dueDate: day))
        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil },
                                    upload: { _, _, _, _ in })

        await inbox.drain()

        let task = try XCTUnwrap(service.tasks.first { $0.title == "Dated share" })
        XCTAssertEqual(task.listIds, ["list-a"])
        XCTAssertEqual(task.isAllDay, true, "the Due row picks a day, not a time")
        let due = try XCTUnwrap(task.dueDateTime, "the Due row's day is the task's due date")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(utc.dateComponents([.year, .month, .day], from: due),
                       DateComponents(year: 2027, month: 3, day: 14))
    }

    /// ADEV-962: a share queued before the Due row existed (no `dueDate` key) still reads.
    func testADEV962_aShareQueuedByAnOlderExtensionStillReads() throws {
        let old = #"[{"data":{"id":"x","title":"Old","createdAt":"2026-12-01T00:00:00Z"},"status":"pending","updatedAt":"2026-12-01T00:00:00Z"}]"#
        try Data(old.utf8).write(to: container.appendingPathComponent("pending_tasks.json"))
        let queued = try shares.loadPendingTasks()
        XCTAssertEqual(queued.map(\.data.title), ["Old"])
        XCTAssertNil(queued.first?.data.dueDate)
    }

    /// ADEV-962: the app leaves core's share composer for the extension — List, Priority and Due,
    /// never Who — with only the lists the person may add to; signing out clears it.
    func testADEV962_theAppPublishesCoresShareComposerForTheExtension() throws {
        var work = TaskList(id: "a", name: "Work")
        work.ownerId = "me"
        work.color = "#ef4444"
        var recipes = TaskList(id: "p", name: "Recipes")
        recipes.ownerId = "someone-else"
        recipes.privacy = .PUBLIC

        ComposerRule.publishShareComposer(lists: [work, recipes], currentUserId: "me", to: shares)
        let composer = try XCTUnwrap(shares.loadComposer(), "the extension can read it")
        XCTAssertEqual(composer.rows, ["list", "priority", "due"])
        XCTAssertFalse(composer.offers("who"))
        XCTAssertEqual(composer.lists.map(\.id), ["a"], "a list the person may not add to is not offered")
        XCTAssertEqual(composer.defaultListId, "a")
        XCTAssertTrue(composer.offersListPick)

        ComposerRule.publishShareComposer(lists: [work], currentUserId: nil, to: shares)
        XCTAssertNil(shares.loadComposer(), "a signed-out app leaves no lists behind")
    }

    /// ADEV-962: the extension's sheet queues what its rows picked.
    func testADEV962_theDraftCarriesTheListAndDueRows() throws {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let data = try XCTUnwrap(SharedTaskDraft.taskData(title: " Read ", notes: "", priority: 0,
                                                          file: nil, listId: "b", dueDate: day))
        XCTAssertEqual(data.listId, "b")
        XCTAssertEqual(data.dueDate, day)
        let plain = try XCTUnwrap(SharedTaskDraft.taskData(title: "Read", notes: "", priority: 0, file: nil))
        XCTAssertNil(plain.listId)
        XCTAssertNil(plain.dueDate)
    }

    // MARK: - Whose share it is (ADEV-1655)

    private func drain(as userId: String?, into service: TaskService) async -> Int {
        await SharedTaskInbox(shares: shares, tasks: service, assigneeId: { userId },
                              upload: { _, _, _, _ in }).drain()
    }

    /// A sign-out cut short leaves the last person's share in the queue: the next one skips it.
    func testADEV1655_aShareOfSomebodyElsesIsSkipped() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        shares.ownerId = "ada"
        try shares.saveSharedTask(SharedTaskData(title: "Ada's"))

        let asBob = await drain(as: "bob", into: service)
        XCTAssertEqual(asBob, 0)
        XCTAssertFalse(service.tasks.contains { $0.title == "Ada's" })
        let signedOut = await drain(as: nil, into: service)
        XCTAssertEqual(signedOut, 0, "nor while nobody is signed in")

        let asAda = await drain(as: "ada", into: service)
        XCTAssertEqual(asAda, 1, "it waits for her")
    }

    /// Somebody who used the app without an account and then signed in is the same person.
    func testADEV1655_aShareFromBeforeSigningInIsStillTheirs() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        shares.ownerId = "local_1"
        try shares.saveSharedTask(SharedTaskData(title: "Before the account"))
        shares.ownerId = nil
        try shares.saveSharedTask(SharedTaskData(title: "From an older build"))

        let created = await drain(as: "ada", into: service)
        XCTAssertEqual(created, 2)
    }

    /// Ada signs out while her first share is uploading: her second must not become a task.
    func testADEV1655_sharesClearedDuringADrainAreNotCreated() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        shares.ownerId = "ada"
        try shares.saveSharedTask(SharedTaskData(title: "First", fileURL: container, fileName: "a.jpg",
                                                 mimeType: "image/jpeg"))
        try shares.saveSharedTask(SharedTaskData(title: "Second"))
        let queue = try XCTUnwrap(shares)

        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { "ada" },
                                    upload: { _, _, _, _ in queue.clearForSignOut() })
        await inbox.drain()

        XCTAssertFalse(service.tasks.contains { $0.title == "Second" })
    }

    // MARK: - Shares that got stuck (ADEV-1656)

    private struct Offline: Error {}

    private func queueFile(named name: String) throws -> URL {
        let url = container.appendingPathComponent(name)
        try Data("jpeg".utf8).write(to: url)
        return url
    }

    /// A failed upload goes again on the next drain, to the task the share already has.
    func testADEV1656_aFailedShareIsTriedAgainWithoutASecondTask() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        try shares.saveSharedTask(SharedTaskData(title: "Retry me", fileURL: try queueFile(named: "a.jpg"),
                                                 fileName: "a.jpg", mimeType: "image/jpeg"))
        var attempts: [String] = []
        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil }, upload: { _, _, _, taskId in
            attempts.append(taskId)
            if attempts.count == 1 { throw Offline() }
        })

        let first = await inbox.drain()
        XCTAssertEqual(first, 0)
        XCTAssertEqual(try shares.loadPendingTasks().map(\.status), [.failed])
        let second = await inbox.drain()

        XCTAssertEqual(second, 1)
        let made = service.tasks.filter { $0.title == "Retry me" }
        XCTAssertEqual(made.count, 1, "no share makes two tasks")
        XCTAssertEqual(attempts, [made[0].id, made[0].id])
        XCTAssertEqual(try shares.loadPendingTasks().count, 0)
    }

    /// Killed before the task was made: the share is still to be created.
    func testADEV1656_aShareStuckCreatingBecomesATask() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let share = SharedTaskData(title: "Stuck", description: "https://example.com")
        try shares.saveSharedTask(share)
        try shares.updateTaskStatus(taskId: share.id, status: .creating)

        let finished = await drain(as: nil, into: service)

        XCTAssertEqual(finished, 1)
        XCTAssertEqual(service.tasks.filter { $0.title == "Stuck" }.count, 1)
        XCTAssertEqual(try shares.loadPendingTasks().count, 0)
    }

    /// Killed after the task was made but before its id was written down: that task is the share's.
    func testADEV1656_aShareStuckAfterItsTaskWasMadeDoesNotMakeAnother() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let share = SharedTaskData(title: "Made already", description: "https://example.com")
        try shares.saveSharedTask(share)
        try shares.updateTaskStatus(taskId: share.id, status: .creating)
        _ = try await service.createTask(listIds: [], title: share.title, description: "https://example.com")

        let finished = await drain(as: nil, into: service)

        XCTAssertEqual(finished, 1)
        XCTAssertEqual(service.tasks.filter { $0.title == "Made already" }.count, 1)
    }

    /// Killed after the file was attached: its copy is gone, so there is nothing left to send.
    func testADEV1656_aShareWhoseFileWentAlreadyIsFinished() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let task = try await service.createTask(listIds: [], title: "Attached")
        let share = SharedTaskData(title: "Attached", fileURL: container.appendingPathComponent("gone.jpg"),
                                   fileName: "gone.jpg", mimeType: "image/jpeg")
        try shares.saveSharedTask(share)
        try shares.updateTaskStatus(taskId: share.id, status: .uploading, createdTaskId: task.id)

        let inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil },
                                    upload: { _, _, _, _ in XCTFail("the file is already attached") })
        let finished = await inbox.drain()

        XCTAssertEqual(finished, 1)
        XCTAssertEqual(try shares.loadPendingTasks().count, 0)
    }

    /// The person deleted the task before its file went: the share is over, not created afresh.
    func testADEV1656_aShareWhoseTaskIsGoneLeavesTheQueue() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let file = try queueFile(named: "b.jpg")
        let share = SharedTaskData(title: "Deleted since", fileURL: file, fileName: "b.jpg", mimeType: "image/jpeg")
        try shares.saveSharedTask(share)
        try shares.updateTaskStatus(taskId: share.id, status: .failed, createdTaskId: "deleted-task", error: "offline")

        _ = await drain(as: nil, into: service)

        XCTAssertFalse(service.tasks.contains { $0.title == "Deleted since" })
        XCTAssertEqual(try shares.loadPendingTasks().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// Launch, becoming active and the network returning come together: one drain at a time, and a
    /// share that arrives during it is not left for the next.
    func testADEV1656_overlappingDrainsMakeOneTaskEachAndMissNothing() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        try shares.saveSharedTask(SharedTaskData(title: "One", fileURL: try queueFile(named: "c.jpg"),
                                                 fileName: "c.jpg", mimeType: "image/jpeg"))
        let queue = try XCTUnwrap(shares)
        var inbox: SharedTaskInbox!
        var uploads = 0
        inbox = SharedTaskInbox(shares: shares, tasks: service, assigneeId: { nil }, upload: { _, _, _, _ in
            uploads += 1
            try queue.saveSharedTask(SharedTaskData(title: "Two"))
            let overlapping = await inbox.drain()
            XCTAssertEqual(overlapping, 0, "the running drain has the queue")
        })

        let finished = await inbox.drain()

        XCTAssertEqual(finished, 2)
        XCTAssertEqual(uploads, 1)
        XCTAssertEqual(service.tasks.filter { $0.title == "One" }.count, 1)
        XCTAssertEqual(service.tasks.filter { $0.title == "Two" }.count, 1)
    }

    func testAnEmptyOrUnreachableQueueIsANoOp_AITD542() async throws {
        let service = TaskService(core: try CoreSearchFixture.session(seeding: []))
        let empty = await SharedTaskInbox(shares: shares, tasks: service).drain()
        XCTAssertEqual(empty, 0)
        let unreachable = await SharedTaskInbox(shares: ShareDataManager(containerURL: nil), tasks: service).drain()
        XCTAssertEqual(unreachable, 0)
    }
}
