//  MacQuickAddDefaultsTests.swift
//  RED-first (as requested): a Mac quick-add must apply the LIST'S DEFAULTS the way iOS does —
//  default priority, due date/time, repeat, assignee and privacy — and anything the user typed or
//  chose must OVERRIDE those defaults, never the other way round.

#if os(macOS)
import XCTest
@testable import Astrid_Mac

final class MacQuickAddDefaultsTests: XCTestCase {

    private func list(defaultPriority: Int? = nil, defaultDueDate: String? = nil,
                      defaultDueTime: String? = nil, defaultRepeating: String? = nil,
                      defaultAssigneeId: String? = nil, defaultIsPrivate: Bool? = nil) -> TaskList {
        var l = TaskList(id: "list-1", name: "Work")
        l.defaultPriority = defaultPriority
        l.defaultDueDate = defaultDueDate
        l.defaultDueTime = defaultDueTime
        l.defaultRepeating = defaultRepeating
        l.defaultAssigneeId = defaultAssigneeId
        l.defaultIsPrivate = defaultIsPrivate
        return l
    }

    // MARK: - ADEV-962: the popover's Due row

    /// The Due row's pick beats the list's default and loses to a typed date, as on iOS; and the
    /// bar's date chip names what the task will get. The pick is years off so that it is never the
    /// real "tomorrow": as Christmas 2026 it failed on Christmas Eve.
    func testADEV962_theDueRowsPickReachesTheTask() throws {
        let pickedDay = try XCTUnwrap(ISO8601DateFormatter().date(from: "2040-03-15T00:00:00Z"))
        let lists = [list(defaultDueDate: "tomorrow")]
        let cleared = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1", lists: lists,
                                           duePick: .none)
        XCTAssertNil(cleared?.whenDate, "No due date beats the list's default")

        let picked = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1", lists: lists,
                                          duePick: .on(pickedDay, isAllDay: true))
        XCTAssertEqual(picked?.whenDate, pickedDay)
        XCTAssertNil(picked?.whenTime)

        let ninePM = try XCTUnwrap(ISO8601DateFormatter().date(from: "2040-03-15T21:00:00Z"))
        let inMyTasks = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "my-tasks", lists: [],
                                             selectionIsVirtual: true,
                                             duePick: .on(ninePM, isAllDay: false))
        XCTAssertEqual(inMyTasks?.whenTime, ninePM, "a timed pick in My Tasks stays timed")

        let global = MacQuickAdd.makeGlobalArgs(rawText: "Buy milk", lists: lists,
                                                duePick: .on(pickedDay, isAllDay: true))
        XCTAssertEqual(global?.whenDate, pickedDay, "the ⌥Space window's Due row reaches the task")

        let typed = MacQuickAdd.makeArgs(rawText: "Buy milk tomorrow", selectedListId: "list-1",
                                         lists: lists, duePick: .on(pickedDay, isAllDay: true))
        XCTAssertNotEqual(typed?.whenDate, pickedDay, "a typed date beats the pick")

        XCTAssertNil(MacQuickAddPreview.dueDateLabel(for: lists[0], pick: .none))
        XCTAssertNotNil(MacQuickAddPreview.dueDateLabel(for: nil, pick: .on(pickedDay, isAllDay: true)))
    }

    // MARK: - Defaults are applied

    func testListDefaultPriorityIsApplied() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                        lists: [list(defaultPriority: 2)])
        XCTAssertEqual(args?.priority, 2, "The list's default priority must be applied")
    }

    func testListDefaultDueDateIsApplied() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                        lists: [list(defaultDueDate: "tomorrow")])
        // An all-day default is the person's tomorrow at UTC midnight, like a typed date (D12);
        // since AITD-646 it is astrid-core's answer, and it carries no time.
        let tomorrow = Calendar.current.dateComponents(
            [.year, .month, .day], from: Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let due = try? XCTUnwrap(args?.whenDate)
        XCTAssertNotNil(due)
        XCTAssertEqual(utc.dateComponents([.year, .month, .day], from: due!), tomorrow,
                       "Default due date 'tomorrow' must land on tomorrow")
        XCTAssertNil(args?.whenTime, "a default with no time is all-day")
    }

    /// AITD-646: a default with a time is a TIMED task. Only `whenDate` used to be passed, so
    /// createTask read "tomorrow at 09:00" as all-day and the time was lost.
    func testAITD646_aListDefaultTimeMakesATimedTask() throws {
        let args = try XCTUnwrap(MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                                      lists: [list(defaultDueDate: "tomorrow",
                                                                   defaultDueTime: "09:00")]))
        let time = try XCTUnwrap(args.whenTime, "a default time must reach createTask")
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        XCTAssertEqual(parts.hour, 9)
        XCTAssertEqual(parts.minute, 0)
    }

    /// AITD-646: "next month", which the Mac list settings offer, is applied (core D59).
    func testAITD646_aNextMonthDefaultIsApplied() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                        lists: [list(defaultDueDate: "next_month")])
        XCTAssertNotNil(args?.whenDate)
    }

    func testListDefaultRepeatIsApplied() {
        let args = MacQuickAdd.makeArgs(rawText: "Water plants", selectedListId: "list-1",
                                        lists: [list(defaultRepeating: "weekly")])
        XCTAssertEqual(args?.repeating, "weekly")
    }

    func testListDefaultAssigneeAndPrivacyAreApplied() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                        lists: [list(defaultAssigneeId: "user-9", defaultIsPrivate: true)])
        XCTAssertEqual(args?.assigneeId, "user-9")
        XCTAssertEqual(args?.isPrivate, true)
    }

    /// A default of 0/"none" means "no default" — it must not stamp priority 0 over nothing.
    func testZeroAndNoneDefaultsAreTreatedAsUnset() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                        lists: [list(defaultPriority: 0, defaultDueDate: "none")])
        XCTAssertNil(args?.priority)
        XCTAssertNil(args?.whenDate)
    }

    // MARK: - What the user says wins

    func testTypedPriorityOverridesTheListDefault() {
        let args = MacQuickAdd.makeArgs(rawText: "Ship release urgent", selectedListId: "list-1",
                                        lists: [list(defaultPriority: 1)])
        XCTAssertEqual(args?.priority, 3, "'urgent' must beat the list's default priority")
    }

    func testTypedDateOverridesTheListDefault() {
        let args = MacQuickAdd.makeArgs(rawText: "Pay rent tomorrow", selectedListId: "list-1",
                                        lists: [list(defaultDueDate: "next_week")])
        // A typed date is an all-day date: the person's tomorrow, at UTC midnight (D12).
        let tomorrow = Calendar.current.dateComponents(
            [.year, .month, .day], from: Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(utc.dateComponents([.year, .month, .day], from: try! XCTUnwrap(args?.whenDate)), tomorrow,
                       "A typed date must beat the list default")
    }

    /// The quick-add checkbox lets the user pick a priority for the next task; that choice must
    /// beat the list default (this is the override iOS offers).
    func testCheckboxOverrideBeatsTheListDefault() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "list-1",
                                        lists: [list(defaultPriority: 1)], priorityOverride: 3)
        XCTAssertEqual(args?.priority, 3)
    }

    /// …but typed text still beats an override, so the last thing the user expressed wins.
    func testTypedPriorityBeatsTheCheckboxOverride() {
        let args = MacQuickAdd.makeArgs(rawText: "Ship it urgent", selectedListId: "list-1",
                                        lists: [list(defaultPriority: 1)], priorityOverride: 1)
        XCTAssertEqual(args?.priority, 3)
    }

    /// My Tasks has no list, so there are no list defaults to apply.
    func testVirtualSelectionAppliesNoListDefaults() {
        let args = MacQuickAdd.makeArgs(rawText: "Buy milk", selectedListId: "__my_tasks__",
                                        lists: [list(defaultPriority: 2)], selectionIsVirtual: true)
        XCTAssertNil(args?.priority)
        XCTAssertTrue(args?.listIds.isEmpty ?? false)
    }
}
#endif
