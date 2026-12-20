import SwiftUI

/// Inline date picker that shows the current date and allows editing. The sheet it opens is the
/// shared `DueEditor` (ADEV-959), which the Mac's popover draws too; this owns the trigger and the
/// sheet around it.
struct InlineDatePicker: View {
    @ThemedPalette private var palette
    let label: String
    @Binding var date: Date?
    var onSave: (() -> Void)?
    var showLabel: Bool = true
    var isAllDay: Bool = true  // Whether this is an all-day task (affects timezone handling)
    /// Sizes the trigger to its content instead of filling the row, so Date, Time and Repeat can
    /// share one line in the task detail (Task 42013da7).
    var compact: Bool = false

    @State private var showingPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            if showLabel {
                Text(label)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textSecondary)
            }

            Button(action: { showingPicker = true }) {
                HStack(spacing: Theme.spacing4) {
                    if let date = date {
                        Text(formatDate(date))
                            .font(Theme.Typography.body())
                            .foregroundColor(palette.textPrimary)
                            .lineLimit(1)
                            // Never truncate in a shared row — "Jul…" is not a date (42013da7).
                            .fixedSize(horizontal: compact, vertical: false)
                    } else {
                        // Words, not a bare calendar glyph: "no date" has to SAY so (42013da7).
                        // The slashed clock and repeat symbols stay — those are states you scan
                        // past, whereas an empty date is a thing you are being asked to fill in.
                        Text(NSLocalizedString("picker.no_due_date", comment: "No due date"))
                            .font(Theme.Typography.body())
                            .foregroundColor(palette.textMuted)
                            .lineLimit(1)
                            .fixedSize(horizontal: compact, vertical: false)
                    }
                    if !compact { Spacer() }
                    // No glyph on the empty state. The calendar icon used to stand in as the
                    // "no date yet" affordance, but the words "No due date" already say that,
                    // and the row leads with a calendar icon of its own — so the placeholder
                    // was carrying two of them.
                    if !compact, date != nil {
                        Image(systemName: "calendar")
                            .foregroundColor(palette.textMuted)
                    }
                }
                .padding(.horizontal, compact ? Theme.spacing8 : Theme.spacing12)
                .padding(.vertical, compact ? Theme.spacing4 : Theme.spacing12)
                .background(palette.bgSecondary)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("datePicker.trigger")
            .sheet(isPresented: $showingPicker) {
                NavigationStack {
                    // Scrolls, like the Time and Repeat sheets. The quick picks plus a whole
                    // calendar are taller than an iPad form sheet, and a bare VStack clipped the
                    // overflow at BOTH ends — so "No due date", the first row, sat above the
                    // sheet's top where nothing could reach it (AITD-511).
                    ScrollView {
                        DueEditor(date: date, isAllDay: isAllDay, onChoose: choose)
                            .padding(.vertical, Theme.spacing16)
                            // A ScrollView hands its content the IDEAL width; the rows have to
                            // fill (42013da7).
                            .frame(maxWidth: .infinity)
                    }
                    .navigationTitle(label)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // "No due date" moved into the quick picks; this is just the way out.
                        ToolbarItem(placement: .cancellationAction) {
                            Button(NSLocalizedString("actions.close", comment: "Close")) {
                                showingPicker = false
                            }
                            .accessibilityIdentifier("sheet.close")
                        }
                    }
                }
                .presentationDetents([.large])
            }
        }
        // Asked as the trigger appears, so the picks are there the moment the sheet opens.
        .task(id: DuePicks.key(date, isAllDay: isAllDay)) {
            await DuePicks.ask(date, isAllDay: isAllDay)
        }
    }

    /// Store what the editor chose. The task's all-day flag is the details' to set: it saves a
    /// date with no time as all-day (`saveDueDate`).
    private func choose(_ choice: DueEditor.Choice) {
        date = choice.date
        guard case .day = choice.pick else {
            showingPicker = false
            onSave?()
            return
        }
        // The calendar: save and close a moment after the tap, so the pick is seen landing.
        _Concurrency.Task {
            try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000) // 0.3s delay
            await MainActor.run {
                onSave?()
                showingPicker = false
            }
        }
    }

    /// The shared label, so iOS and Mac cannot disagree about which day a task
    /// is due. This was 70 lines of timezone arithmetic living privately here —
    /// see DueDateLabel for why it moved.
    private func formatDate(_ date: Date) -> String {
        DueDateLabel.text(for: date, isAllDay: isAllDay)
    }
}
