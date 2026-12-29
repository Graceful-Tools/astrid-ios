//  SortFilterPickers.swift
//  iPhone/iPad: the rows of a Sort & Filters form (ADEV-1440, ADEV-1451) — the Sort Order section
//  and the Filters section, in the core's order. List Settings' Filters tab (`ListSortFiltersTab`)
//  and a project's Sort & Filters sheet (`ProjectSortFiltersSheet`) both draw these; what a change
//  saves is theirs. The Mac's rows are `MacSortFilterRows`.

#if os(iOS)
import SwiftUI

struct SortFilterPickers: View {
    let rows: [ListSortFilterChoices.Row]
    /// Saves one field; nil clears it.
    let write: (SortFilterField, String?) -> Void

    @ThemedPalette private var palette

    var body: some View {
        Section(NSLocalizedString("lists.sort_by", comment: "")) {
            ForEach(rows.filter { $0.field == .sortBy }) { row($0) }
        }
        Section(NSLocalizedString("lists.filters", comment: "")) {
            ForEach(rows.filter { $0.field != .sortBy }) { row($0) }
        }
    }

    @ViewBuilder
    private func row(_ row: ListSortFilterChoices.Row) -> some View {
        switch row.control {
        case .single(let choices, let people, let selected):
            Picker(row.title, selection: Binding(get: { selected }, set: { write(row.field, $0) })) {
                ForEach(choices) { Text(verbatim: $0.label).tag($0.value) }
                if !people.isEmpty {
                    Divider()
                    ForEach(people) { Text(verbatim: $0.label).tag($0.value) }
                }
            }
            .accessibilityIdentifier(row.accessibilityId)
        case .multi(let multi):
            multiSelect(row, multi)
        }
    }

    /// Board state (ADEV-969): the board's columns, every one ticked until you untick it.
    private func multiSelect(_ row: ListSortFilterChoices.Row, _ multi: ListSortFilterChoices.Multi) -> some View {
        Menu {
            ForEach(multi.toggles) { toggle in
                Toggle(toggle.label, isOn: Binding(get: { toggle.isShown }, set: { _ in write(row.field, toggle.value) }))
            }
            if let showAll = multi.showAll {
                Divider()
                Button(showAll.label) { write(row.field, showAll.value) }
            }
        } label: {
            HStack {
                Text(row.title)
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Text(multi.summary)
                    .foregroundColor(palette.textMuted)
            }
        }
        // Several taps to pick "Waiting and Ideas": the menu stays open between them.
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier(row.accessibilityId)
    }
}
#endif
