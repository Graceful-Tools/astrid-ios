//  ListQuickAddDefaultsTests.swift
//  `defaultAssigneeId` has three meanings on the wire (documented in ListDefaults):
//    nil          → "task_creator": the new task goes to whoever creates it
//    "unassigned" → nobody
//    an id        → that person
//  Mac was collapsing nil and "unassigned" into "no assignee", so a list whose default is the
//  creator produced UNASSIGNED tasks. These pinned the Swift copy, `NewTaskDefaults`; since
//  AITD-646 they run against astrid-core's `quickAddDefaults`, which replaced it.

import AstridCore
import XCTest
@testable import Astrid_App

final class ListQuickAddDefaultsTests: XCTestCase {

    private let me = "user-me"

    private func assignee(_ value: String?, currentUserId: String?) -> String? {
        ListQuickAddDefaults.assignee(listDefault: value, currentUserId: currentUserId)
    }

    func testNilMeansTheTaskCreator() {
        XCTAssertEqual(assignee(nil, currentUserId: me), me, "nil is 'task_creator', not 'no assignee'")
    }

    func testExplicitUnassignedMeansNobody() {
        XCTAssertNil(assignee("unassigned", currentUserId: me))
    }

    func testASpecificIdIsHonoured() {
        XCTAssertEqual(assignee("user-9", currentUserId: me), "user-9")
    }

    /// Signed out, "task creator" cannot be resolved — better unassigned than a bogus id.
    func testNoCurrentUserFallsBackToUnassigned() {
        XCTAssertNil(assignee(nil, currentUserId: nil))
    }

    /// An empty string is an ABSENT value, not the literal "unassigned" — so it means the same as
    /// nil: task creator.
    func testEmptyStringIsTreatedAsAbsentNotUnassigned() {
        XCTAssertEqual(assignee("", currentUserId: me), me)
    }

    // MARK: - AITD-646: the whole answer comes from the core

    private let now = ISO8601DateFormatter().date(from: "2026-09-07T12:00:00Z")!
    private let california = TimeZone(secondsFromGMT: -7 * 3600)!

    /// A list set to "next month" — which the iOS and Mac list settings offer — keeps its default
    /// now that quick-add asks the core (core D59).
    func testAITD646_aNextMonthListKeepsItsDefault() {
        var list = TaskList(id: "l1", name: "Work", privacy: .PRIVATE)
        list.defaultDueDate = "next_month"
        let answer = ListQuickAddDefaults.resolve(list, currentUserId: me, now: now, timeZone: california)
        XCTAssertEqual(answer.dueDateTime.map { ISO8601DateFormatter().string(from: $0) },
                       "2026-10-07T00:00:00Z")
        XCTAssertTrue(answer.isAllDay)
    }

    /// A date default with a time is a TIMED task at that local time, not an all-day one.
    func testAITD646_aDefaultTimeMakesATimedTask() {
        var list = TaskList(id: "l1", name: "Work", privacy: .PRIVATE)
        list.defaultDueDate = "tomorrow"
        list.defaultDueTime = "17:00"
        let answer = ListQuickAddDefaults.resolve(list, currentUserId: me, now: now, timeZone: california)
        XCTAssertEqual(answer.dueDateTime.map { ISO8601DateFormatter().string(from: $0) },
                       "2026-09-09T00:00:00Z")
        XCTAssertFalse(answer.isAllDay)
    }

    /// The repeat badge previews only a real repeat.
    func testAITD646_onlyARealRepeatIsPreviewed() {
        var list = TaskList(id: "l1", name: "Work", privacy: .PRIVATE)
        list.defaultRepeating = "weekly"
        XCTAssertEqual(ListQuickAddDefaults.resolve(list, currentUserId: nil).repeating, "weekly")
        list.defaultRepeating = "never"
        XCTAssertNil(ListQuickAddDefaults.resolve(list, currentUserId: nil).repeating)
        XCTAssertNil(ListQuickAddDefaults.resolve(nil, currentUserId: nil).repeating)
    }

    // MARK: - ADEV-953: iOS quick add takes every default from the core

    private func iso(_ date: Date?) -> String? { date.map { ISO8601DateFormatter().string(from: $0) } }

    private var opinionatedList: TaskList {
        var list = TaskList(id: "l1", name: "Work", privacy: .PRIVATE)
        list.defaultPriority = 2
        list.defaultAssigneeId = "user-9"
        list.defaultDueDate = "tomorrow"
        list.defaultDueTime = "17:00"
        list.defaultIsPrivate = true
        list.defaultRepeating = "weekly"
        return list
    }

    /// The task iOS quick add creates in a list with every default set is the core's answer: the
    /// same priority, assignee, timed due date, privacy and repeat the Mac's add bar gives.
    func testADEV953_aListsDefaultsGiveTheCoresTask() {
        let fields = ListQuickAddDefaults.quickAddFields(
            list: opinionatedList, myTasks: nil, currentUserId: me, now: now, timeZone: california)
        XCTAssertEqual(fields.priority, 2)
        XCTAssertEqual(fields.assigneeId, "user-9")
        XCTAssertEqual(iso(fields.whenDate), "2026-09-09T00:00:00Z")
        XCTAssertEqual(iso(fields.whenTime), "2026-09-09T00:00:00Z", "a default time makes a timed task")
        XCTAssertTrue(fields.isPrivate)
        XCTAssertEqual(fields.repeating, "weekly")
    }

    /// What the person picked or typed wins over the list's defaults; "unassigned" is a choice.
    func testADEV953_choicesAndTypedValuesBeatTheDefaults() {
        let typedDue = ISO8601DateFormatter().date(from: "2026-12-25T00:00:00Z")!
        let fields = ListQuickAddDefaults.quickAddFields(
            list: opinionatedList, myTasks: nil, currentUserId: me,
            chosenPriority: 1, chosenAssigneeId: "unassigned",
            parsedPriority: 3, parsedDue: typedDue, parsedRepeating: "daily",
            now: now, timeZone: california)
        XCTAssertEqual(fields.priority, 3, "typed priority beats the picker and the list")
        XCTAssertNil(fields.assigneeId, "unassigned is nobody")
        XCTAssertEqual(iso(fields.whenDate), "2026-12-25T00:00:00Z")
        XCTAssertNil(fields.whenTime, "a typed date is all-day")
        XCTAssertEqual(fields.repeating, "daily")
    }

    /// My Tasks has no list: its filter stands in for defaults (one priority, a due day), asked of
    /// the same core rule, and the task is still the creator's.
    func testADEV953_myTasksFilterStandsInForDefaults() {
        let prefs = MyTasksPreferences(filterPriority: [3], filterDueDate: "today")
        let fields = ListQuickAddDefaults.quickAddFields(
            list: nil, myTasks: prefs, currentUserId: me, now: now, timeZone: california)
        XCTAssertEqual(fields.priority, 3)
        XCTAssertEqual(fields.assigneeId, me)
        XCTAssertEqual(iso(fields.whenDate), "2026-09-07T00:00:00Z")
        XCTAssertNil(fields.whenTime)
        XCTAssertFalse(fields.isPrivate)

        let unfiltered = ListQuickAddDefaults.quickAddFields(
            list: nil, myTasks: MyTasksPreferences(filterPriority: [1, 2]), currentUserId: me,
            now: now, timeZone: california)
        XCTAssertEqual(unfiltered.priority, 0, "two priorities filtered is no default")
        XCTAssertNil(unfiltered.whenDate)
        XCTAssertEqual(unfiltered.assigneeId, me)
    }

    // MARK: - ADEV-962: the composer's Due row

    /// The Due row's pick sits between the title and the list: "No due date" drops the list's
    /// default, a picked day replaces it (timed or all-day as picked), and untouched keeps it.
    func testADEV962_theDueRowsPickBeatsTheListsDefault() {
        let cleared = ListQuickAddDefaults.quickAddFields(
            list: opinionatedList, myTasks: nil, currentUserId: me, chosenDue: .none,
            now: now, timeZone: california)
        XCTAssertNil(cleared.whenDate, "No due date beats the list's default")
        XCTAssertNil(cleared.whenTime)

        let christmas = ISO8601DateFormatter().date(from: "2026-12-25T00:00:00Z")!
        let allDay = ListQuickAddDefaults.quickAddFields(
            list: opinionatedList, myTasks: nil, currentUserId: me,
            chosenDue: .on(christmas, isAllDay: true), now: now, timeZone: california)
        XCTAssertEqual(iso(allDay.whenDate), "2026-12-25T00:00:00Z")
        XCTAssertNil(allDay.whenTime, "an all-day pick stays all-day on a list with a default time")

        let nineAM = ISO8601DateFormatter().date(from: "2026-12-25T17:00:00Z")!
        let timed = ListQuickAddDefaults.quickAddFields(
            list: nil, myTasks: nil, currentUserId: me,
            chosenDue: .on(nineAM, isAllDay: false), now: now, timeZone: california)
        XCTAssertEqual(iso(timed.whenDate), "2026-12-25T17:00:00Z")
        XCTAssertEqual(iso(timed.whenTime), "2026-12-25T17:00:00Z", "a timed pick keeps its time")

        let untouched = ListQuickAddDefaults.quickAddFields(
            list: opinionatedList, myTasks: nil, currentUserId: me, chosenDue: .listDefault,
            now: now, timeZone: california)
        XCTAssertEqual(iso(untouched.whenDate), "2026-09-09T00:00:00Z", "untouched is the list's default")
    }

    /// A date typed into the title still wins over the Due row, as it wins over the list.
    func testADEV962_aTypedDateBeatsTheDueRow() {
        let typed = ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z")!
        let picked = ISO8601DateFormatter().date(from: "2026-12-25T17:00:00Z")!
        let due = ListQuickAddDefaults.resolveDue(typed: typed, pick: .on(picked, isAllDay: false),
                                                  listDefault: nil, listDefaultIsAllDay: true)
        XCTAssertEqual(iso(due.whenDate), "2026-12-31T00:00:00Z")
        XCTAssertNil(due.whenTime)
    }

    /// What the editor shows: the pick, else the default; and a stored nil is "No due date".
    func testADEV962_theDueRowShowsThePickOrTheDefault() {
        let monday = ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z")!
        XCTAssertEqual(ListQuickAddDefaults.DuePick.chosen(nil, isAllDay: true), .none)
        XCTAssertEqual(ListQuickAddDefaults.DuePick.chosen(monday, isAllDay: true), .on(monday, isAllDay: true))
        let shown = ListQuickAddDefaults.DuePick.listDefault.shown(listDefault: monday, listDefaultIsAllDay: false)
        XCTAssertEqual(shown.date, monday)
        XCTAssertFalse(shown.isAllDay)
        XCTAssertNil(ListQuickAddDefaults.DuePick.none.shown(listDefault: monday, listDefaultIsAllDay: true).date)
    }

    /// The sheet's rows follow the core composer's order, Due last (ADEV-962).
    func testADEV962_theSheetDrawsTheDueRowLast() {
        XCTAssertEqual(QuickAddSheetRows.rows(offersList: true, offersWho: true, offersPriority: true,
                                              offersDue: true),
                       [.list, .who, .priority, .due])
        XCTAssertEqual(QuickAddSheetRows.Row.due.mark, TaskFieldMark.when)
    }
}
