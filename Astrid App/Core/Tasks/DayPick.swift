import Foundation

/// A new DAY picked for a task that has a TIME: the task moves to that day and keeps its time
/// (AITD-635).
///
/// The date picker's quick picks are astrid-core's answer, and each one is the reader's calendar
/// day stored the way an all-day date is stored: UTC midnight. Task details used to put that value
/// straight into a TIMED task's date. West of UTC, "Tomorrow" at UTC midnight is still this
/// afternoon locally, so the date chip went on showing the old day, and the next time edit took its
/// day from it and wrote the old day back to the server. That was the reported revert.
nonisolated enum DayPick {

    /// The instant a timed task moves to when `day` is picked: that calendar day, at the hour and
    /// minute `existing` already had, in `calendar`'s time zone.
    ///
    /// - Parameter dayIsUTCMidnight: true for a quick pick (the day is read in UTC, where it was
    ///   written); false for the calendar's own pick, a local instant whose day is read locally.
    static func keepingTime(of existing: Date, on day: Date, dayIsUTCMidnight: Bool,
                            calendar: Calendar = .current) -> Date {
        var dayCalendar = Calendar(identifier: .gregorian)
        dayCalendar.timeZone = dayIsUTCMidnight ? TimeZone(identifier: "UTC")! : calendar.timeZone
        let picked = dayCalendar.dateComponents([.year, .month, .day], from: day)
        let time = calendar.dateComponents([.hour, .minute, .second], from: existing)

        var combined = DateComponents()
        combined.year = picked.year
        combined.month = picked.month
        combined.day = picked.day
        combined.hour = time.hour
        combined.minute = time.minute
        combined.second = time.second
        return calendar.date(from: combined) ?? day
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Storage form for an all-day date: midnight UTC on the LOCAL calendar day of `date` — the
    /// 8th picked in the calendar stores the 8th, whatever the reader's offset from UTC. Both
    /// platforms' due editor (`DueEditor`, ADEV-959) store a calendar day this way.
    static func utcMidnight(ofLocalDay date: Date, calendar: Calendar = .current) -> Date {
        return utcCalendar.date(from: midnight(of: calendar.dateComponents([.year, .month, .day], from: date))) ?? date
    }

    /// The inverse: the local-calendar date on the UTC day an all-day date is stored on, so a
    /// calendar highlights the right square.
    static func localDay(ofAllDay date: Date, calendar: Calendar = .current) -> Date {
        return calendar.date(from: midnight(of: utcCalendar.dateComponents([.year, .month, .day], from: date))) ?? date
    }

    /// Midnight on `day`'s year, month and day, each set explicitly.
    private static func midnight(of day: DateComponents) -> DateComponents {
        var components = DateComponents()
        components.year = day.year
        components.month = day.month
        components.day = day.day
        components.hour = 0
        components.minute = 0
        components.second = 0
        return components
    }
}
