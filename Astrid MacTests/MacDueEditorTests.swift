//  MacDueEditorTests.swift
//  Astrid for Mac — ADEV-959: the Mac's due-date popover is the shared `DueEditor` under the Mac's
//  own typed field, not a second copy of the clear row, quick picks and calendar.

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import Astrid_Mac

@MainActor
final class MacDueEditorTests: XCTestCase {

    private var pacific: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func tomorrowPick() -> DueOptions.DatePick {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.date(from: DateComponents(year: 2026, month: 12, day: 20))!
        return DueOptions.DatePick(titleKey: "picker.tomorrow", daysFromToday: 1,
                                   dueDateTime: WireDate.string(from: day), isSelected: false)
    }

    /// The popover is the Mac's typed field, then exactly the editor's rows.
    func testADEV959ThePopoverIsTheTypedFieldThenTheEditorsRows() {
        let pick = tomorrowPick()
        XCTAssertEqual(MacDueDatePopover.rows([pick]), [.typedEntry, .clear, .quickPick(pick), .calendar])
        XCTAssertEqual(DueEditor.rows([pick]).count + 1, MacDueDatePopover.rows([pick]).count)
    }

    /// The Mac takes the editor's rule, iOS's: "Tomorrow" on a 9:30 task keeps 9:30 (AITD-635).
    /// The popover used to turn the task all-day, dropping its time.
    func testADEV959AQuickPickOnATimedTaskKeepsItsTimeOnTheMac() {
        let nineThirty = pacific.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9, minute: 30))!
        let choice = DueEditor.choose(.quickPick(tomorrowPick()), date: nineThirty, isAllDay: false,
                                      calendar: pacific)
        XCTAssertEqual(choice?.isAllDay, false)
        XCTAssertEqual(choice.map { pacific.dateComponents([.day, .hour, .minute], from: $0.date!) },
                       DateComponents(day: 20, hour: 9, minute: 30))
    }

    /// The Mac's day conversions are the shared ones now, not a private copy.
    func testADEV959TheMacsDayConversionsAreTheSharedOnes() {
        let afternoon = pacific.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 16))!
        let stored = MacWhenDate.utcMidnight(ofLocalDay: afternoon, calendar: pacific)
        XCTAssertEqual(stored, DayPick.utcMidnight(ofLocalDay: afternoon, calendar: pacific))
        XCTAssertEqual(MacWhenDate.localDay(ofAllDay: stored, calendar: pacific),
                       DayPick.localDay(ofAllDay: stored, calendar: pacific))
    }

    /// The editor lays out on the Mac.
    func testADEV959TheEditorLaysOutOnTheMac() {
        let host = NSHostingView(rootView: DueEditor(date: nil, isAllDay: true) { _ in }.frame(width: 240))
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }
}
#endif
