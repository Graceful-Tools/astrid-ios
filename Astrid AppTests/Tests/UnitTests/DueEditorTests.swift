import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-959 — one due-date editor for every surface. Task details' sheet (`InlineDatePicker`) and
/// the Mac's popover (`MacDueDatePicker`) each drew their own "No due date" row, quick picks and
/// calendar, and each turned a pick into a stored date by its own rule. They now draw `DueEditor`
/// and take its rule, so a quick add Due row can draw the same editor.
@MainActor
final class DueEditorTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// A calendar west of UTC, where a UTC-midnight day is still the previous afternoon.
    private var pacific: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func utcMidnight(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func pick(_ key: String, _ days: Int, _ date: Date, selected: Bool = false) -> DueOptions.DatePick {
        DueOptions.DatePick(titleKey: key, daysFromToday: days,
                            dueDateTime: WireDate.string(from: date), isSelected: selected)
    }

    // MARK: - What the editor shows

    /// "No due date" is the first choice, the core's picks follow in its order, and there is
    /// exactly one calendar, last — the order both platforms drew.
    func testADEV959ClearFirstThenTheCorePicksThenOneCalendar() {
        let today = pick("picker.today", 0, utcMidnight(2026, 12, 19))
        let tomorrow = pick("picker.tomorrow", 1, utcMidnight(2026, 12, 20))
        XCTAssertEqual(DueEditor.rows([today, tomorrow]),
                       [.clear, .quickPick(today), .quickPick(tomorrow), .calendar])
        XCTAssertEqual(DueEditor.rows([]), [.clear, .calendar])
    }

    /// An all-day date is stored at UTC midnight; the calendar highlights that same LOCAL day.
    func testADEV959TheCalendarShowsAnAllDayDateAsItsLocalDay() {
        let stored = utcMidnight(2026, 12, 8)
        let shown = DueEditor.calendarDay(date: stored, isAllDay: true, calendar: pacific)
        XCTAssertEqual(pacific.dateComponents([.year, .month, .day], from: shown),
                       DateComponents(year: 2026, month: 12, day: 8))
        // A timed date is shown as itself, and a preview (the Mac's typing) wins over both.
        let timed = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(DueEditor.calendarDay(date: timed, isAllDay: false, calendar: pacific), timed)
        let preview = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(DueEditor.calendarDay(date: stored, isAllDay: true, shownDay: preview,
                                             calendar: pacific), preview)
    }

    // MARK: - The one rule: what a pick stores

    func testADEV959ClearingTakesTheDateAway() {
        let choice = DueEditor.choose(.clear, date: utcMidnight(2026, 12, 8), isAllDay: true)
        XCTAssertNil(choice?.date)
    }

    /// A quick pick on a task with no date, or an all-day one, stores the core's day as all-day.
    func testADEV959AQuickPickStoresTheCoresDayAsAllDay() {
        let tomorrow = pick("picker.tomorrow", 1, utcMidnight(2026, 12, 20))
        for existing in [nil, utcMidnight(2026, 12, 8)] {
            let choice = DueEditor.choose(.quickPick(tomorrow), date: existing, isAllDay: true, calendar: pacific)
            XCTAssertEqual(choice?.date, utcMidnight(2026, 12, 20))
            XCTAssertEqual(choice?.isAllDay, true)
        }
        // No date yet is all-day, whatever the task said (task 0b057b7a).
        let undated = DueEditor.choose(.quickPick(tomorrow), date: nil, isAllDay: false, calendar: pacific)
        XCTAssertEqual(undated?.date, utcMidnight(2026, 12, 20))
        XCTAssertEqual(undated?.isAllDay, true)
    }

    /// A quick pick on a TIMED task moves it to that day and keeps its time (AITD-635), in the
    /// reader's time zone — west of UTC the pick's UTC midnight is still the day before.
    func testADEV959AQuickPickOnATimedTaskKeepsItsTime() {
        let nineAM = pacific.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9, minute: 30))!
        let tomorrow = pick("picker.tomorrow", 1, utcMidnight(2026, 12, 20))
        let choice = DueEditor.choose(.quickPick(tomorrow), date: nineAM, isAllDay: false, calendar: pacific)
        XCTAssertEqual(choice?.isAllDay, false)
        XCTAssertEqual(choice.map { pacific.dateComponents([.year, .month, .day, .hour, .minute], from: $0.date!) },
                       DateComponents(year: 2026, month: 12, day: 20, hour: 9, minute: 30))
    }

    /// The calendar's day on a task with no date is an all-day date at UTC midnight on that local
    /// day — not the clock time the calendar's `Date()` carried (task 0b057b7a).
    func testADEV959ACalendarDayOnAnUndatedTaskIsAllDay() {
        let localAfternoon = pacific.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 16, minute: 55))!
        for wasAllDay in [true, false] {
            let choice = DueEditor.choose(.day(localAfternoon), date: nil, isAllDay: wasAllDay, calendar: pacific)
            XCTAssertEqual(choice?.date, utcMidnight(2026, 12, 8), "was all-day: \(wasAllDay)")
            XCTAssertEqual(choice?.isAllDay, true)
        }
    }

    /// The calendar's day on an all-day task stores that local day at UTC midnight; on a timed
    /// task it keeps the time.
    func testADEV959ACalendarDayKeepsWhatTheTaskAlreadyIs() {
        let localAfternoon = pacific.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 16))!
        let allDay = DueEditor.choose(.day(localAfternoon), date: utcMidnight(2026, 12, 8), isAllDay: true,
                                      calendar: pacific)
        XCTAssertEqual(allDay?.date, utcMidnight(2026, 12, 22))
        XCTAssertEqual(allDay?.isAllDay, true)

        let nineAM = pacific.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        let timed = DueEditor.choose(.day(localAfternoon), date: nineAM, isAllDay: false, calendar: pacific)
        XCTAssertEqual(timed?.isAllDay, false)
        XCTAssertEqual(timed.map { pacific.dateComponents([.year, .month, .day, .hour, .minute], from: $0.date!) },
                       DateComponents(year: 2026, month: 12, day: 22, hour: 9, minute: 0))
    }

    /// A pick the core gave no date for chooses nothing, rather than clearing the task.
    func testADEV959AQuickPickWithNoDateChoosesNothing() {
        let broken = DueOptions.DatePick(titleKey: "picker.today", daysFromToday: 0,
                                         dueDateTime: "not a date", isSelected: false)
        XCTAssertNil(DueEditor.choose(.quickPick(broken), date: nil, isAllDay: true))
    }

    /// The editor lays out on iOS (its rows and calendar), so quick add can draw it in a sheet.
    func testADEV959TheEditorLaysOut() {
        let host = UIHostingController(rootView: DueEditor(date: nil, isAllDay: true) { _ in })
        let size = host.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertGreaterThan(size.height, 0)
    }
}
