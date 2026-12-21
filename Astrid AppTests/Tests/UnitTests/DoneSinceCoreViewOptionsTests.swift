import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-1048 (core ADEV-1043, design/EXCEPTIONS.md AP5): the board's Done-since menu — which
/// periods it offers, in what order, which one a board starts on, the words and where each period
/// starts — is astrid-core's `viewOptions` answer, on iOS and Mac alike. Nothing here is a Swift
/// table: every expectation is read back out of the core.
final class DoneSinceCoreViewOptionsTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func core(_ saved: String? = nil, today: String? = nil) throws -> ViewOptions {
        try CoreRules.viewOptions(doneSince: saved, today: today)
    }

    /// The menu draws the core's rows, in the core's order, under the core's keys.
    func testADEV1048_menuRowsAreCoresRowsInCoresOrder() throws {
        let rows = DoneSince.menu(selected: .thisWeek)
        let answer = try core()
        XCTAssertEqual(rows.map(\.kind), answer.doneSince.map(\.kind))
        XCTAssertEqual(rows.map(\.titleKey), answer.doneSince.map(\.titleKey))
        XCTAssertEqual(DoneSince.menuTitleKey, answer.menuTitleKey)
        // Each row that is a choice round-trips to its kind; Pick a date… is the shell's own day.
        for row in rows {
            switch row.choice {
            case .some(let choice): XCTAssertEqual(choice.kind, row.kind)
            case .none: XCTAssertEqual(row.kind, "date")
            }
        }
    }

    /// The saved choice is the one the core ticks.
    func testADEV1048_theTickedRowIsTheCoresSelection() throws {
        for since in [DoneSince.today, .thisWeek, .thisMonth, .thisYear, .all, .date(at("2026-11-01T00:00:00Z"))] {
            let ticked = DoneSince.menu(selected: since).filter(\.isSelected).map(\.kind)
            let coreTicked = try core(since.kind).doneSince.filter(\.isSelected).map(\.kind)
            XCTAssertEqual(ticked, coreTicked, "\(since)")
            XCTAssertEqual(ticked, [since.kind])
        }
    }

    /// A board starts on the period the core names when nothing is saved.
    func testADEV1048_theDefaultIsTheCoresUnsavedSelection() throws {
        let coreDefault = try core().doneSince.first(where: \.isSelected)?.kind
        XCTAssertEqual(DoneSince.default.kind, coreDefault)
        let defaults = UserDefaults(suiteName: "DoneSinceCoreViewOptionsTests")!
        defaults.removePersistentDomain(forName: "DoneSinceCoreViewOptionsTests")
        XCTAssertEqual(DoneSince.load(listId: "L", userId: "u", defaults: defaults).kind, coreDefault)
    }

    /// Every preset starts on the local day the core reaches back to — the week start included,
    /// whatever the calendar's own first weekday.
    func testADEV1048_presetStartsAreTheCoresDays() throws {
        // Sunday 20 December 2026: the Monday-first week reaches back six days.
        let now = at("2026-12-20T15:00:00Z")
        let answer = try core(today: "2026-12-20")
        for pick in answer.doneSince {
            guard let since = DoneSince(kind: pick.kind) else { continue }   // `date` is the person's
            let expected = pick.start.map { at("\($0)T00:00:00Z") }
            for first in 1...7 {
                var calendar = utc
                calendar.firstWeekday = first
                XCTAssertEqual(since.start(now: now, calendar: calendar), expected, "\(pick.kind), firstWeekday \(first)")
            }
        }
        XCTAssertEqual(answer.weekStart, 1)
        XCTAssertEqual(DoneSince.thisWeek.start(now: now, calendar: utc), at("2026-12-14T00:00:00Z"))
        // The day sent is the wire's Gregorian day whatever the person's calendar.
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = utc.timeZone
        XCTAssertEqual(DoneSince.thisWeek.start(now: now, calendar: buddhist), at("2026-12-14T00:00:00Z"))
        XCTAssertEqual(DoneSince.thisYear.start(now: now, calendar: buddhist), at("2026-01-01T00:00:00Z"))
    }

    /// The words a preset says are the core's keys.
    func testADEV1048_presetLabelsAreTheCoresKeys() throws {
        let answer = try core()
        for pick in answer.doneSince {
            guard let since = DoneSince(kind: pick.kind) else { continue }
            XCTAssertEqual(since.label(), NSLocalizedString(pick.titleKey, comment: ""), pick.kind)
            XCTAssertNotEqual(since.label(), pick.titleKey, "\(pick.titleKey) is not in Localizable.strings")
        }
    }
}
