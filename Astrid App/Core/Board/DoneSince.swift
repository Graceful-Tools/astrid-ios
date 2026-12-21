//  DoneSince.swift
//  Astrid — how far back a board's Done column goes, iOS and Mac alike (ADEV-131).
//
//  Jon, 2026-11-19: "add a 'since x date' on the Done count… with a quick way to tap and pick the
//  date to go back to… saved per-list-per user". The header reads "Done · 15 ✓ This week": the
//  count is the Done cards finished since the period started, and the cards are those same ones.
//  A card's time is `CompletedOnLabel.completedAt` — the stamp its date pill shows and astrid-core
//  sorts Done by. Saved on the device, per person and list, which the task allows ("can be on the
//  interface").
//
//  What the menu offers is astrid-core's `viewOptions` answer (ADEV-1048, core ADEV-1043): the
//  periods and their order, the one a board starts on, their words, the week they count in
//  (Monday, whatever the locale — web's `doneSinceCutoff` agrees) and the local day each preset
//  reaches back to. Presets roll with the clock; a picked date stays until it is changed. What is
//  left here is the menu's state, the person's own day, and where the choice is saved.

import AstridCore
import Foundation

enum DoneSince: Equatable, Hashable {
    case today
    case thisWeek
    case thisMonth
    case thisYear
    /// Since the start of this day.
    case date(Date)
    case all

    /// The core's name for the period — what `viewOptions` reads and answers with.
    var kind: String {
        switch self {
        case .today: return "today"
        case .thisWeek: return "this_week"
        case .thisMonth: return "this_month"
        case .thisYear: return "this_year"
        case .date: return "date"
        case .all: return "all_time"
        }
    }

    /// The period the core names `kind`; nil for `date`, whose day only the person can give, and
    /// for a kind this build does not know.
    init?(kind: String) {
        switch kind {
        case "today": self = .today
        case "this_week": self = .thisWeek
        case "this_month": self = .thisMonth
        case "this_year": self = .thisYear
        case "all_time": self = .all
        default: return nil
        }
    }

    /// Where a board starts before its person picks anything: the core's unsaved selection.
    static var `default`: DoneSince {
        options().doneSince.first(where: \.isSelected).flatMap { DoneSince(kind: $0.kind) } ?? .thisWeek
    }

    /// The menu's title key.
    static var menuTitleKey: String { options().menuTitleKey }

    /// One row of the Done-since menu, as the core offers it.
    struct MenuRow: Identifiable, Equatable {
        let kind: String
        let titleKey: String
        let isSelected: Bool
        /// The period this row chooses; nil for Pick a date…, which asks the person for a day.
        let choice: DoneSince?
        var id: String { kind }
    }

    /// The core's rows, in its order, with `selected` ticked.
    static func menu(selected: DoneSince) -> [MenuRow] {
        options(selected.kind).doneSince.map { pick in
            MenuRow(kind: pick.kind, titleKey: pick.titleKey, isSelected: pick.isSelected,
                    choice: DoneSince(kind: pick.kind))
        }
    }

    /// The first moment counted, or nil for All time: for a preset, the start of the local day the
    /// core reaches back to from `now`'s day in `calendar`.
    func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .date(let day):
            return calendar.startOfDay(for: day)
        case .all:
            return nil
        case .today, .thisWeek, .thisMonth, .thisYear:
            let day = Self.localDay(calendar.timeZone)
            let start = Self.options(kind, today: day.format(now)).doneSince.first(where: { $0.kind == kind })?.start
            return start.flatMap { try? day.parse($0) }.map(calendar.startOfDay(for:))
                ?? calendar.startOfDay(for: now)
        }
    }

    /// The core's answer. The rule is pure and only a malformed request is refused, so this does
    /// not fail in practice; if it did, the menu would offer no periods and a preset would count
    /// from the start of today rather than show nothing.
    private static func options(_ doneSince: String? = nil, today: String? = nil) -> ViewOptions {
        do {
            return try CoreRules.viewOptions(doneSince: doneSince, today: today)
        } catch {
            AppLog.debug("❌ [DoneSince] viewOptions failed: \(error)")
            return ViewOptions(weekStart: 1, menuTitleKey: "done_since.menu_title", doneSince: [])
        }
    }

    /// The wire's local day, `YYYY-MM-DD`, in `timeZone` — Gregorian whatever the person's calendar,
    /// as the core reads it.
    private static func localDay(_ timeZone: TimeZone) -> Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
    }

    /// What the board asks astrid-core for (ADEV-140): `"all"`, or the period's start as an
    /// RFC 3339 instant. The core then holds every card finished since it, in place of the list's
    /// recently-completed window — a day by default, which capped every period at the last day.
    func wireValue(now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let start = start(now: now, calendar: calendar) else { return "all" }
        return start.formatted(.iso8601)
    }

    /// The Done cards finished since the start, in their order. Open tasks never count.
    func filter(_ tasks: [Task], now: Date = Date(), calendar: Calendar = .current) -> [Task] {
        let start = start(now: now, calendar: calendar)
        return tasks.filter { task in
            guard let finished = CompletedOnLabel.completedAt(task) else { return false }
            guard let start else { return true }
            return finished >= start
        }
    }

    /// "This week", "since Sun, Nov 1" (the year only when it is not this year), "All time".
    func label(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch self {
        case .today, .thisWeek, .thisMonth, .thisYear, .all:
            // The core's word for the period.
            let key = Self.options().doneSince.first(where: { $0.kind == kind })?.titleKey
            return NSLocalizedString(key ?? "done_since.\(kind)", comment: "")
        case .date(let day):
            let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
            var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                         timeZone: calendar.timeZone)
                .weekday(.abbreviated)
                .month(.abbreviated)
                .day()
            if !sameYear { style = style.year() }
            return String(format: NSLocalizedString("board.done_since.since_date", comment: ""),
                          day.formatted(style))
        }
    }

    /// The header's count: "15 ✓ This week" — the same plain U+2713 check as the card's pill.
    static func headerText(count: Int, label: String) -> String {
        String(format: NSLocalizedString("board.done_since.header", comment: ""), count, label)
    }

    /// What VoiceOver reads for the header's count: "15 done, This week".
    static func accessibilityLabel(count: Int, label: String) -> String {
        String(format: NSLocalizedString("board.done_since.accessibility", comment: ""), count, label)
    }

    // MARK: - Saved per person and list

    private static func key(listId: String, userId: String?) -> String {
        "board.doneSince.\(userId ?? "anonymous").\(listId)"
    }

    /// What is stored: a preset's name, or a picked day's seconds since 1970.
    private var stored: String {
        switch self {
        case .today: return "today"
        case .thisWeek: return "week"
        case .thisMonth: return "month"
        case .thisYear: return "year"
        case .all: return "all"
        case .date(let day): return "date:\(day.timeIntervalSince1970)"
        }
    }

    private init?(stored: String) {
        switch stored {
        case "today": self = .today
        case "week": self = .thisWeek
        case "month": self = .thisMonth
        case "year": self = .thisYear
        case "all": self = .all
        default:
            guard stored.hasPrefix("date:"),
                  let seconds = TimeInterval(stored.dropFirst("date:".count)) else { return nil }
            self = .date(Date(timeIntervalSince1970: seconds))
        }
    }

    static func load(listId: String, userId: String?, defaults: UserDefaults = .standard) -> DoneSince {
        defaults.string(forKey: key(listId: listId, userId: userId)).flatMap(DoneSince.init(stored:)) ?? .default
    }

    func save(listId: String, userId: String?, defaults: UserDefaults = .standard) {
        defaults.set(stored, forKey: Self.key(listId: listId, userId: userId))
    }
}
