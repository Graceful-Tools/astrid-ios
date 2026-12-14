//  ListTaskCountTests.swift
//  Regression guard for AITD-414 — "Offline Astrid has 0" for the per-list counts in the left
//  side menu.
//
//  `ListSidebarView` decided membership with `task.lists?.contains { $0.id == list.id }` — the
//  HYDRATED list objects. `CDTask.toDomainModel()` restores `listIds` and sets `lists: nil`, so
//  after a cold launch with no network every task was present, every task knew its list ids, and
//  the sidebar asked the one field that had not survived. Every regular list badged 0.
//
//  The rule now lives in `Core/Lists/ListTaskCount.swift`, promoted from the Mac's
//  `MacListCount`, which had already got this right. These are iOS's guards on the shared rule;
//  `MacListCountTests` covers the same rule through the Mac's forwarder.

import XCTest
@testable import Astrid_App

final class ListTaskCountTests: XCTestCase {

    private func task(_ id: String, listIds: [String]? = nil, lists: [TaskList]? = nil,
                      completed: Bool = false) -> Task {
        var t = Task(id: id, title: "Task \(id)", completed: completed)
        t.listIds = listIds
        t.lists = lists
        return t
    }

    private func list(_ id: String = "list-1", virtual: Bool = false) -> TaskList {
        var l = TaskList(id: id, name: "Work")
        l.isVirtual = virtual
        l.filterCompletion = "all"
        return l
    }

    // MARK: - THE BUG

    /// THE OFFLINE SHAPE: a task rehydrated from CoreData carries `listIds` and NOTHING in
    /// `lists`. This is the whole of AITD-414 — counting by the hydrated objects alone made
    /// every sidebar badge read 0 as soon as the app was launched without a network.
    func testAITD414TaskWithOnlyListIdsIsCounted() {
        let offlineShape = [task("a", listIds: ["list-1"]), task("b", listIds: ["list-1"])]

        XCTAssertEqual(ListTaskCount.count(offlineShape, list: list()), 2,
                       "offline every list in the sidebar badged 0 — the whole task")
    }

    /// The other representation still counts: a task that arrived hydrated but without ids
    /// (some API responses embed `lists` only) must not vanish from the badge either.
    func testATaskWithOnlyHydratedListsIsCounted() {
        XCTAssertEqual(
            ListTaskCount.count([task("a", lists: [list()])], list: list()), 1)
    }

    /// Both representations on one task is the COMMON case online — count it once.
    func testATaskCarryingBothRepresentationsCountsOnce() {
        let both = task("a", listIds: ["list-1"], lists: [list()])

        XCTAssertEqual(ListTaskCount.count([both], list: list()), 1)
        XCTAssertEqual(ListTaskCount.counts([both], lists: [list()], virtualCounts: [:])["list-1"], 1,
                       "the batch pass double-counted a task that carried both")
    }

    // MARK: - The rules the badge already had

    /// The point of the badge: how much is LEFT, so completed tasks do not count.
    func testCountsOnlyIncompleteTasks() {
        let tasks = [task("a", listIds: ["list-1"]),
                     task("b", listIds: ["list-1"], completed: true)]

        XCTAssertEqual(ListTaskCount.count(tasks, list: list()), 1)
    }

    func testIgnoresTasksInOtherLists() {
        let tasks = [task("a", listIds: ["list-1"]), task("b", listIds: ["other"])]

        XCTAssertEqual(ListTaskCount.count(tasks, list: list()), 1)
    }

    /// A public list that is only BROWSED — not one of yours, so its tasks are not synced —
    /// has no local membership to count; the server's number is all there is.
    func testABrowsedPublicListTrustsTheServerCount() {
        var publicList = list()
        publicList.privacy = .PUBLIC
        publicList.taskCount = 42

        XCTAssertEqual(ListTaskCount.count([], list: publicList, synced: false), 42)
        XCTAssertEqual(ListTaskCount.counts([], lists: [], browsedPublicLists: [publicList],
                                            virtualCounts: [:])[publicList.id], 42)
    }

    /// AITD-671 — "Astrid bugs and requests show a large number (18) in side list". The list is
    /// PUBLIC and the viewer owns it, so its tasks ARE synced; but `taskCount` arrived with the
    /// list and a delta sync only resends a list whose own `updatedAt` changed, which completing
    /// a task does not do. The badge stayed frozen at the 18 open months ago, with 3 open now.
    func testAITD671ASyncedPublicListCountsItsOpenTasksNotTheStaleServerCount() {
        var bugs = list("bugs")
        bugs.privacy = .PUBLIC
        bugs.ownerId = "jon"
        bugs.taskCount = 18
        let tasks = [task("a", listIds: ["bugs"]), task("b", listIds: ["bugs"]),
                     task("c", listIds: ["bugs"]), task("d", listIds: ["bugs"], completed: true)]

        XCTAssertEqual(ListTaskCount.count(tasks, list: bugs), 3)
        XCTAssertEqual(ListTaskCount.counts(tasks, lists: [bugs], virtualCounts: [:])["bugs"], 3)
        // The same list also listed in the public browser: a list you OWN keeps its live count.
        XCTAssertEqual(ListTaskCount.counts(tasks, lists: [bugs], browsedPublicLists: [bugs],
                                            virtualCounts: [:], userId: "jon")["bugs"], 3)
    }

    /// ADEV-888 — "Astrid Onboarding" showed 3 in the left menu with 6 open. Jon had been an admin
    /// of that public list, so the app synced it and some of its tasks; then he stopped being one.
    /// `/api/v1/lists` stopped returning it, but a delta pass never says so and a full pass keeps
    /// it (`GET /lists/:id` answers 200 for any public list), so the cache still holds the list
    /// with Jon as admin and only the tasks it had synced. The fresh public listing, which leaves
    /// out every list you own or administer, is the proof that copy is stale: its number wins.
    func testADEV888AStaleSyncedCopyOfAPublicListYouNoLongerManageTakesTheServerCount() {
        var cached = list("onboarding")
        cached.privacy = .PUBLIC
        cached.ownerId = "astrid"
        cached.listMembers = [ListMember(id: "m1", listId: "onboarding", userId: "jon", role: "admin")]
        var listed = list("onboarding")
        listed.privacy = .PUBLIC
        listed.ownerId = "astrid"
        listed.taskCount = 6
        let synced = [task("a", listIds: ["onboarding"]), task("b", listIds: ["onboarding"]),
                      task("c", listIds: ["onboarding"])]

        XCTAssertEqual(ListTaskCount.counts(synced, lists: [cached], browsedPublicLists: [listed],
                                            virtualCounts: [:], userId: "jon")["onboarding"], 6,
                       "the cached copy still names you admin, so its 3 synced tasks are not the list")
        // A plain member is in the public listing too, and a public list counts ALL its open
        // tasks (Jon, reopening ADEV-888) — not the part of it this member happens to sync.
        var member = cached
        member.listMembers = [ListMember(id: "m1", listId: "onboarding", userId: "jon", role: "member")]
        XCTAssertEqual(ListTaskCount.counts(synced, lists: [member], browsedPublicLists: [listed],
                                            virtualCounts: [:], userId: "jon")["onboarding"], 6)
        // No roster at all on the cached copy: still the listing's number.
        var bare = cached
        bare.listMembers = nil
        XCTAssertEqual(ListTaskCount.counts(synced, lists: [bare], browsedPublicLists: [listed],
                                            virtualCounts: [:], userId: "jon")["onboarding"], 6)
        // Jon's private copy is its own list: neither count takes the other's tasks.
        let copy = list("onboarding-copy")
        let both = synced + [task("d", listIds: ["onboarding-copy"])]
        let counts = ListTaskCount.counts(both, lists: [cached, copy], browsedPublicLists: [listed],
                                          virtualCounts: [:], userId: "jon")
        XCTAssertEqual(counts["onboarding"], 6)
        XCTAssertEqual(counts["onboarding-copy"], 1)
    }

    /// ADEV-888, reopened — PR #642 changed nothing on the device: the badge still said 3. The
    /// sidebar's public lists come through `TaskList(publicList:)`, and that mapper dropped the
    /// row's `taskCount`, so every "the server's number wins" branch saw nil and fell back to the
    /// 3 synced tasks. This goes through the mapper, as the sidebar does.
    func testADEV888ThePublicListingsCountSurvivesTheMapperAndWins() {
        let row = PublicListData(id: "onboarding", name: "Astrid Onboarding", description: nil,
                                 color: nil, privacy: nil, publicListType: "collaborative",
                                 imageUrl: nil, createdAt: nil, updatedAt: nil,
                                 owner: UserData(id: "astrid", name: "Astrid", email: nil, image: nil),
                                 admins: nil, taskCount: 6, memberCount: 2)
        let listed = TaskList(publicList: row)
        XCTAssertEqual(listed.taskCount, 6, "the mapper dropped the server's count")

        var cached = list("onboarding")
        cached.privacy = .PUBLIC
        cached.ownerId = "astrid"
        cached.listMembers = [ListMember(id: "m1", listId: "onboarding", userId: "jon", role: "member")]
        let synced = [task("a", listIds: ["onboarding"]), task("b", listIds: ["onboarding"]),
                      task("c", listIds: ["onboarding"])]
        XCTAssertEqual(ListTaskCount.counts(synced, lists: [cached], browsedPublicLists: [listed],
                                            virtualCounts: [:], userId: "jon")["onboarding"], 6)
    }

    /// The sidebar asks the public listing again when an open task on one of its lists comes or
    /// goes, so the server's number follows a completion (ADEV-888). The signature it keys on
    /// changes then, and only then.
    func testADEV888TheRefreshSignatureFollowsOpenTasksOnListedPublicLists() {
        var listed = list("onboarding")
        listed.privacy = .PUBLIC
        let open = [task("a", listIds: ["onboarding"]), task("b", listIds: ["mine"])]
        let before = ListTaskCount.publicRefreshSignature(open, listed: [listed])
        XCTAssertEqual(before, ListTaskCount.publicRefreshSignature(open + [task("c", listIds: ["mine"])],
                                                                    listed: [listed]),
                       "a task on a list of yours does not refetch the public listing")
        var done = open
        done[0].completed = true
        XCTAssertNotEqual(before, ListTaskCount.publicRefreshSignature(done, listed: [listed]))
    }

    /// A saved filter on a public list of yours is still a saved filter: its number comes from
    /// the core, not from a `taskCount` snapshot (AITD-671).
    func testAITD671ASyncedPublicSavedFilterIsAskedOfTheCore() {
        var smart = list(virtual: true)
        smart.privacy = .PUBLIC
        smart.taskCount = 18
        XCTAssertEqual(ListTaskCount.counts([], lists: [smart], virtualCounts: [smart.id: 2])[smart.id], 2)
    }

    /// A saved-filter list counts whatever its filters admit — asked of astrid-core (AITD-460),
    /// whose rows the list draws, not the sidebar's old private copy, which had drifted.
    func testAVirtualListCountsWhatItsFiltersAdmit() throws {
        var smart = list(virtual: true)
        smart.filterCompletion = "incomplete"
        let tasks = [task("a", listIds: ["anywhere"]),
                     task("b", listIds: ["anywhere"], completed: true)]

        let virtual = try CoreRowsFixture.counts(tasks, lists: [smart], currentUserId: nil)
        XCTAssertEqual(virtual[smart.id], 1)
        XCTAssertEqual(ListTaskCount.counts(tasks, lists: [smart], virtualCounts: virtual)[smart.id], 1)
    }

    /// The drift the old private copy had: it applied no repeating filter at all, so a list
    /// filtered to repeating tasks badged every task it could see.
    func testAVirtualListHonoursTheRepeatingFilterTheOldCopyIgnored() throws {
        var repeatingOnly = list(virtual: true)
        repeatingOnly.isVirtual = true
        repeatingOnly.filterRepeating = "daily"
        var daily = task("a", listIds: ["anywhere"])
        daily.repeating = .daily
        let oneOff = task("b", listIds: ["anywhere"])

        XCTAssertEqual(try CoreRowsFixture.counts([daily, oneOff], lists: [repeatingOnly], currentUserId: nil)[repeatingOnly.id], 1,
                       "the sidebar's private filter copy ignored filterRepeating entirely")
    }

    /// Before the core has answered, a saved filter has no badge rather than a wrong 0.
    func testAVirtualListTheCoreHasNotAnsweredForHasNoBadge_AITD460() {
        XCTAssertNil(ListTaskCount.counts([task("a")], lists: [list(virtual: true)], virtualCounts: [:])["list-1"])
    }

    func testTheBatchPassAgreesWithTheSingleCount() {
        let tasks = [task("a", listIds: ["work"]), task("b", listIds: ["home"]),
                     task("c", listIds: ["work"], completed: true)]
        let work = list("work"), home = list("home")

        let batch = ListTaskCount.counts(tasks, lists: [work, home], virtualCounts: [:])

        XCTAssertEqual(batch["work"], ListTaskCount.count(tasks, list: work))
        XCTAssertEqual(batch["home"], ListTaskCount.count(tasks, list: home))
    }

    func testNoTasksIsZeroNotAMissingBadge() {
        XCTAssertEqual(ListTaskCount.count([], list: list()), 0)
    }
}
