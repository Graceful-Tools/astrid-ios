//  SortFilterPickers.swift
//  iPhone/iPad: the sort and filter pickers of a Sort & Filters form (ADEV-1440) — the Sort Order
//  section and the Filters section. List Settings' Filters tab (`ListSortFiltersTab`) and a
//  project's Sort & Filters sheet (`ProjectSortFiltersSheet`) both draw these; what a change saves
//  is theirs, through the binding. The Mac's rows are `MacSortFilterRows`.

#if os(iOS)
import SwiftUI

struct SortFilterPickers<Extra: View>: View {
    @Binding var values: SortFilterValues
    /// What each picker offers, from the core, with the lists "in lists" names added by name.
    let choices: [ListSortFilterChoices.Field: [ListSortFilterChoices.Choice]]
    /// The people Who and Assigned By offer after the core's choices.
    let members: [User]
    /// A last row of the caller's own: a list's board state.
    @ViewBuilder var extra: Extra

    var body: some View {
        Section(NSLocalizedString("lists.sort_by", comment: "")) {
            picker(.sortBy, "lists.sort_order")
        }

        Section(NSLocalizedString("lists.filters", comment: "")) {
            picker(.filterCompletion, "lists.task_completion")
            picker(.filterAssignee, "tasks.assignee", people: members)
            picker(.filterDueDate, "tasks.due_date")
            picker(.filterPriority, "tasks.priority")
            picker(.filterAssignedBy, "lists.assigned_by", people: members)
            picker(.filterRepeating, "lists.repeating")
            picker(.filterInLists, "lists.list_membership")
            extra
        }
    }

    private func picker(_ field: ListSortFilterChoices.Field, _ titleKey: String, people: [User] = []) -> some View {
        Picker(NSLocalizedString(titleKey, comment: ""), selection: $values[field]) {
            ForEach(choices[field] ?? []) { choice in
                Text(verbatim: choice.label).tag(choice.value)
            }
            if !people.isEmpty {
                Divider()
                ForEach(people) { person in
                    Text(verbatim: person.displayName).tag(person.id)
                }
            }
        }
        .accessibilityIdentifier("sortFilter.\(field.rawValue)")
    }
}
#endif
