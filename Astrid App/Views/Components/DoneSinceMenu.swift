import SwiftUI

/// The Done column's count, as a menu choosing how far back Done goes (ADEV-131): "15 ✓ This week",
/// and on tap the periods astrid-core's `viewOptions` offers, in its order (ADEV-1048) — the quick
/// picks, Pick a date… and All time. iOS and Mac alike; both draw the label as the shared
/// `BoardHeaderBadge` (ADEV-166).
struct DoneSinceMenu<Label: View>: View {
    @Binding var since: DoneSince
    let count: Int
    @ViewBuilder let label: (String) -> Label

    @State private var pickingDate = false
    @State private var pickedDay = Date()

    var body: some View {
        let text = DoneSince.headerText(count: count, label: since.label())
        let rows = DoneSince.menu(selected: since)
        Menu {
            Section(NSLocalizedString(DoneSince.menuTitleKey, comment: "")) {
                ForEach(rows) { row in
                    if let choice = row.choice {
                        self.choice(choice, isSelected: row.isSelected)
                    } else {
                        // Pick a date…: the person's own day; once picked, the row names it.
                        Button {
                            if case .date(let day) = since { pickedDay = day } else { pickedDay = Date() }
                            pickingDate = true
                        } label: {
                            if row.isSelected {
                                SwiftUI.Label(since.label(), systemImage: "checkmark")
                            } else {
                                Text(NSLocalizedString(row.titleKey, comment: ""))
                            }
                        }
                    }
                }
            }
        } label: {
            label(text)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(DoneSince.accessibilityLabel(count: count, label: since.label()))
        .accessibilityIdentifier("board.done.since")
        .popover(isPresented: $pickingDate) {
            DatePicker(NSLocalizedString(pickDateKey, comment: ""),
                       selection: $pickedDay, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding()
                .frame(minWidth: 300)
                .onChange(of: pickedDay) { _, day in
                    since = .date(day)
                    pickingDate = false
                }
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
        }
    }

    /// The core's word for Pick a date…, which also names the date picker.
    private var pickDateKey: String {
        DoneSince.menu(selected: since).first(where: { $0.choice == nil })?.titleKey ?? "done_since.pick_date"
    }

    private func choice(_ option: DoneSince, isSelected: Bool) -> some View {
        Button {
            since = option
        } label: {
            if isSelected {
                SwiftUI.Label(option.label(), systemImage: "checkmark")
            } else {
                Text(option.label())
            }
        }
    }
}
