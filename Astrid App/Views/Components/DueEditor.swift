//  DueEditor.swift
//  The one due-date editor (ADEV-959). Compiled into the iOS and Mac targets: task details'
//  sheet (`InlineDatePicker`) and the Mac's popover (`MacDueDatePicker`) draw this view and take
//  its rule. They own the trigger and how it opens and closes; neither draws its own choices.

import SwiftUI

/// "No due date", the core's quick picks (`dueDateOptions`, AITD-461) and one calendar — and the
/// one rule that turns a pick into what the task stores.
///
/// Every pick is reported with the date and all-day flag it stores (`Choice`). What a pick means
/// beyond that — save now, close, wait for the calendar's animation — is the owner's call.
struct DueEditor: View {
    /// What was picked.
    enum Pick: Equatable {
        /// "No due date": a choice in the list, first, in red (42013da7).
        case clear
        /// One of the core's quick picks: a day, stored as an all-day date at UTC midnight (D48).
        case quickPick(DueOptions.DatePick)
        /// The calendar's day: a LOCAL calendar day.
        case day(Date)
    }

    /// A pick and what the task stores for it.
    struct Choice: Equatable {
        let pick: Pick
        /// nil: the task has no due date.
        let date: Date?
        let isAllDay: Bool
    }

    /// The editor's rows, in order: clearing first, the core's picks in its order, then EXACTLY
    /// one calendar (two is a bug the Mac has shipped once). The Mac puts its typed field above.
    enum Row: Equatable {
        case clear
        case quickPick(DueOptions.DatePick)
        case calendar
    }

    static func rows(_ picks: [DueOptions.DatePick]) -> [Row] {
        [.clear] + picks.map { .quickPick($0) } + [.calendar]
    }

    /// What `pick` stores on a task holding `date` / `isAllDay`. nil when the pick names no day.
    ///
    /// - A quick pick on a TIMED task moves it to that day and keeps its time (AITD-635); otherwise
    ///   it is the core's day, all-day.
    /// - The calendar's day on a task with no date is all-day: there is no time to keep, and the
    ///   calendar's `Date()` would invent one from the clock (task 0b057b7a). Otherwise the task
    ///   stays what it is — all-day at UTC midnight, or timed at its own time.
    static func choose(_ pick: Pick, date: Date?, isAllDay: Bool,
                       calendar: Calendar = .current) -> Choice? {
        switch pick {
        case .clear:
            return Choice(pick: pick, date: nil, isAllDay: isAllDay)
        case .quickPick(let option):
            guard let picked = option.date else { return nil }
            if !isAllDay, let existing = date {
                return Choice(pick: pick,
                              date: DayPick.keepingTime(of: existing, on: picked, dayIsUTCMidnight: true,
                                                        calendar: calendar),
                              isAllDay: false)
            }
            return Choice(pick: pick, date: picked, isAllDay: true)
        case .day(let day):
            guard let existing = date, !isAllDay else {
                return Choice(pick: pick, date: DayPick.utcMidnight(ofLocalDay: day, calendar: calendar),
                              isAllDay: true)
            }
            return Choice(pick: pick,
                          date: DayPick.keepingTime(of: existing, on: day, dayIsUTCMidnight: false,
                                                    calendar: calendar),
                          isAllDay: false)
        }
    }

    /// The day the calendar highlights: a preview if the owner has one (the Mac's typing), else
    /// the task's LOCAL day — an all-day date is stored at UTC midnight — else today.
    static func calendarDay(date: Date?, isAllDay: Bool, shownDay: Date? = nil,
                            calendar: Calendar = .current) -> Date {
        if let shownDay { return shownDay }
        guard let date else { return Date() }
        return isAllDay ? DayPick.localDay(ofAllDay: date, calendar: calendar) : date
    }

    let date: Date?
    let isAllDay: Bool
    /// A day the calendar shows instead of the stored one, until something is picked.
    var shownDay: Date? = nil
    /// The calendar's drawn width, for an owner that sizes itself around it (the Mac's popover).
    var onCalendarWidth: ((CGFloat) -> Void)? = nil
    let onChoose: (Choice) -> Void

    @ThemedPalette private var palette
    @ObservedObject private var duePicks = DuePicks.shared
    /// The last picks the core gave, drawn while a new question is out.
    @State private var lastQuickPicks: [DueOptions.DatePick] = []

    private var quickPicks: [DueOptions.DatePick] {
        DuePicks.options(date, isAllDay: isAllDay)?.dates ?? lastQuickPicks
    }

    private func choose(_ pick: Pick) {
        if let choice = Self.choose(pick, date: date, isAllDay: isAllDay) { onChoose(choice) }
    }

    private var calendarSelection: Binding<Date> {
        Binding(get: { Self.calendarDay(date: date, isAllDay: isAllDay, shownDay: shownDay) },
                set: { choose(.day($0)) })
    }

    var body: some View {
        editorBody
            .task(id: DuePicks.key(date, isAllDay: isAllDay)) {
                await DuePicks.ask(date, isAllDay: isAllDay)
                if let picks = DuePicks.options(date, isAllDay: isAllDay)?.dates { lastQuickPicks = picks }
            }
    }

    #if os(macOS)
    // The Mac: centred, outlined rows (`MacPickerRow`) and the calendar scaled up for a pointer.
    private var editorBody: some View {
        VStack(alignment: .center, spacing: MacFieldPicker.rowSpacing) {
            ForEach(Array(Self.rows(quickPicks).enumerated()), id: \.offset) { _, row in
                switch row {
                case .clear:
                    MacPickerRow(title: NSLocalizedString("picker.no_due_date", comment: ""),
                                 isDestructive: true, isChecked: date == nil) { choose(.clear) }
                case .quickPick(let option):
                    MacPickerRow(title: NSLocalizedString(option.titleKey, comment: ""),
                                 isChecked: option.isSelected) { choose(.quickPick(option)) }
                case .calendar:
                    Divider().padding(.vertical, AstridTokens.Space.s2)
                    // `scaleEffect` does not change layout, so MacScaled measures the natural size
                    // and reserves scale × that — otherwise the grid overlaps what sits above it.
                    MacScaled(scale: MacFieldPicker.calendarScale,
                              onReserve: { onCalendarWidth?($0.width) }) {
                        calendarPicker
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }
    #else
    // iOS: full-width rows on the secondary background (PickerRowMetrics), a divider, the calendar.
    private var editorBody: some View {
        VStack(spacing: PickerRowMetrics.sectionSpacing) {
            VStack(spacing: PickerRowMetrics.rowSpacing) {
                // The calendar row is drawn below the divider, outside the list's padding.
                ForEach(Array(Self.rows(quickPicks).filter { $0 != .calendar }.enumerated()),
                        id: \.offset) { _, row in
                    switch row {
                    case .clear:
                        pickRow(NSLocalizedString("picker.no_due_date", comment: "No due date"),
                                tint: palette.errorInk, check: palette.errorInk, isChecked: date == nil,
                                verticalPadding: PickerRowMetrics.clearRowVerticalPadding,
                                identifier: "datePicker.option.none") { choose(.clear) }
                    case .quickPick(let option):
                        pickRow(NSLocalizedString(option.titleKey, comment: ""),
                                tint: palette.textPrimary, check: Theme.accent, isChecked: option.isSelected,
                                verticalPadding: PickerRowMetrics.rowVerticalPadding,
                                identifier: "datePicker.option." + option.titleKey) { choose(.quickPick(option)) }
                    case .calendar:
                        EmptyView()
                    }
                }
            }
            .padding(.horizontal, Theme.spacing16)

            Divider()
                .background(palette.border)
                .padding(.horizontal, Theme.spacing16)

            // No header: the calendar is self-evident (42013da7).
            calendarPicker
                .padding(.horizontal, Theme.spacing8)
        }
    }

    private func pickRow(_ title: String, tint: Color, check: Color, isChecked: Bool,
                         verticalPadding: CGFloat, identifier: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(Theme.Typography.body())
                    .foregroundColor(tint)
                Spacer()
                if isChecked {
                    Image(systemName: "checkmark").foregroundColor(check)
                }
            }
            .padding(.horizontal, PickerRowMetrics.rowHorizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bgSecondary)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
    #endif

    private var calendarPicker: some View {
        DatePicker(NSLocalizedString("tasks.due_date", comment: ""), selection: calendarSelection,
                   displayedComponents: [.date])
            .datePickerStyle(.graphical)
            .labelsHidden()
    }
}
