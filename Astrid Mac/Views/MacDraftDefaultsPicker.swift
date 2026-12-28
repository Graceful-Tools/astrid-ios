//  MacDraftDefaultsPicker.swift
//  Astrid for Mac — the "what will this task start as" options popover (AITD-387).
//
//  ONE PICKER, TWO PLACES. The add bar at the bottom of a list has always had it; the global
//  ⌥Space window had nothing, so the same act — typing a task and pressing Return — offered
//  priority and assignee in one place and not the other. Jon, AITD-387: the quick-add window
//  "should have all the same options as the add task input".
//
//  It was a private `@ViewBuilder` inside MacRootView. Copying it into the quick-add window would
//  have made two pickers to keep in step, which is the thing ASTRID.md rule 8 is about — so it
//  moved here instead and MacRootView now uses this one too.
//
//  THE VIEW IS DUMB ON PURPOSE. It is handed its choices rather than reaching into
//  ListMemberService, because the two callers disagree about where choices come from: the add bar
//  offers the current list's members, and the quick-add window has no list at all. Resolving that
//  in here would mean the view knowing what My Tasks is.

#if os(macOS)
import SwiftUI

/// Someone the next task can be assigned to.
struct MacAssigneeChoice: Identifiable, Equatable {
    let id: String
    let label: String
    /// False for an agent that cannot be given the task (the core's `isAssignable`, ADEV-1123).
    var isAssignable = true
    /// Why not, from the shared row (`AssigneeRow.whyNot`).
    var whyNot: String? = nil

    /// The row's words. A menu row has no second line, so an agent that cannot be picked says why
    /// beside its name.
    var menuLabel: String { whyNot.map { "\(label) · \($0)" } ?? label }
}

/// The pure half — what the picker offers and what it calls the default.
///
/// Separated from the view so it can be tested: "which name does the default row show" was the
/// part that used to be wrong in a way no build error would catch.
enum MacDraftDefaults {

    /// What the "list default" row should SAY, rather than an abstract "List default" the user
    /// then has to guess at.
    ///
    /// `defaultAssigneeId` is the destination list's default; My Tasks has no list, so it passes
    /// nil and gets "Unassigned" — which is the truth there, and is also why a task added from
    /// the quick-add window shows up in My Tasks at all ("mine or unassigned").
    static func defaultAssigneeLabel(defaultAssigneeId: String?,
                                     currentUserId: String?,
                                     members: [MacAssigneeChoice]) -> String {
        let id = ListQuickAddDefaults.assignee(listDefault: defaultAssigneeId, currentUserId: currentUserId)
        guard let id, !id.isEmpty else { return NSLocalizedString("assignee.unassigned", comment: "") }
        if id == currentUserId { return NSLocalizedString("lists.me", comment: "") }
        return members.first { $0.id == id }?.label ?? NSLocalizedString("lists.me", comment: "")
    }

    /// Who the picker offers, beyond "default" and "unassigned".
    ///
    /// With a list, that is its members. WITHOUT one (My Tasks) it is just you — a task with no
    /// list has no membership to draw names from, and offering an empty picker would be a control
    /// that does nothing. Being able to say "this one is mine" is the point of the option there.
    static func assigneeChoices(members: [MacAssigneeChoice],
                                currentUserId: String?,
                                hasList: Bool) -> [MacAssigneeChoice] {
        if hasList { return members }
        guard let currentUserId, !currentUserId.isEmpty else { return [] }
        return [MacAssigneeChoice(id: currentUserId,
                                  label: NSLocalizedString("lists.me", comment: ""))]
    }

    /// The override after `tag` is picked in the Who menu: nil for the default row, and the old one
    /// for an agent that cannot be picked — the menu disables its row, and this holds the rule
    /// whatever AppKit makes of that (ADEV-1123).
    static func assigneeOverride(picking tag: String, from choices: [MacAssigneeChoice],
                                 current: String?) -> String? {
        if tag.isEmpty { return nil }
        if choices.contains(where: { $0.id == tag && !$0.isAssignable }) { return current }
        return tag
    }
}

/// Override the defaults for the NEXT task only — the same idea as iOS's quick-add picker.
struct MacDraftDefaultsPicker: View {
    /// nil = use the default. Set by the priority row.
    @Binding var priorityOverride: Int?
    /// nil = use the default, "unassigned" = explicitly nobody, else a user id.
    @Binding var assigneeOverride: String?

    /// The priority currently in force — the override if there is one, else the destination's.
    let resolvedPriority: Task.Priority
    /// What the default row says the default actually is.
    let defaultAssigneeLabel: String
    /// Who can be picked, from `MacDraftDefaults.assigneeChoices`.
    let assigneeChoices: [MacAssigneeChoice]
    /// False on a board that refuses a priority (AITD-491): the row would set a value the new
    /// task drops.
    var offersPriority = true
    /// A project's lists, for the List row (ADEV-927): the core's choices when it offers the row
    /// (`ProjectViewRule.NewTask.listRow`, ADEV-933); empty outside a project or when not offered.
    var listChoices: [TaskList] = []
    /// The list the task is going to, which the List row shows.
    var chosenListId: String? = nil
    var onChooseList: ((String) -> Void)? = nil
    /// Set where no list is a destination too (the global entry, ADEV-962): the List row leads
    /// with it, and picking it calls `onChooseList("")`.
    var noListLabel: String? = nil
    /// The Due row (ADEV-962), set when the core's composer offers one: the pick for the next task
    /// over the destination's default date, as iOS's sheet keeps it.
    var duePick: Binding<ListQuickAddDefaults.DuePick>? = nil
    var defaultDue: (date: Date?, isAllDay: Bool) = (nil, true)
    @ThemedPalette private var palette

    private func shownDue(_ pick: ListQuickAddDefaults.DuePick) -> (date: Date?, isAllDay: Bool) {
        pick.shown(listDefault: defaultDue.date, listDefaultIsAllDay: defaultDue.isAllDay)
    }

    /// The task details' own date control (MacDueDatePicker over the shared DueEditor). The editor
    /// sets the all-day flag before the date, so the date's setter reads the flag it just set.
    @ViewBuilder private func dueRow(_ pick: Binding<ListQuickAddDefaults.DuePick>) -> some View {
        let allDay = Binding(get: { shownDue(pick.wrappedValue).isAllDay },
                             set: { flag in pick.wrappedValue = .chosen(shownDue(pick.wrappedValue).date, isAllDay: flag) })
        let date = Binding(get: { shownDue(pick.wrappedValue).date },
                           set: { pick.wrappedValue = .chosen($0, isAllDay: allDay.wrappedValue) })
        Text(NSLocalizedString("tasks.when", comment: ""))
            .macFont(MacTypography.label).foregroundStyle(palette.textMuted)
        MacDueDatePicker(date: date, isAllDay: allDay, onCommit: {})
            .accessibilityIdentifier("quickAdd.duePicker")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !listChoices.isEmpty, let onChooseList {
                Text(NSLocalizedString("lists.list", comment: ""))
                    .macFont(MacTypography.label).foregroundStyle(Theme.textMuted)
                Picker("", selection: Binding(
                    get: { chosenListId ?? (noListLabel == nil ? listChoices.first?.id ?? "" : "") },
                    set: { onChooseList($0) }
                )) {
                    if let noListLabel { Text(verbatim: noListLabel).tag("") }
                    ForEach(listChoices) { list in Text(verbatim: list.name).tag(list.id) }
                }
                .labelsHidden()
                .accessibilityIdentifier("quickAdd.listPicker")
            }
            if offersPriority {
                Text(NSLocalizedString("tasks.priority", comment: ""))
                    .macFont(MacTypography.label).foregroundStyle(Theme.textMuted)
                // The SAME styled picker the task detail uses — ○ ! !! !!! in their priority colours,
                // not plain text buttons.
                MacPriorityPicker(selection: Binding(
                    get: { resolvedPriority },
                    set: { priorityOverride = $0.rawValue }
                ))
            }
            Text(NSLocalizedString("tasks.assignee", comment: ""))
                .macFont(MacTypography.label).foregroundStyle(Theme.textMuted)
            Picker("", selection: Binding(
                get: { assigneeOverride ?? "" },
                set: {
                    assigneeOverride = MacDraftDefaults.assigneeOverride(picking: $0, from: assigneeChoices,
                                                                         current: assigneeOverride)
                }
            )) {
                Text(String(format: NSLocalizedString("mac.list_default_is", comment: ""),
                            defaultAssigneeLabel)).tag("")
                Text(NSLocalizedString("assignee.unassigned", comment: "")).tag("unassigned")
                ForEach(assigneeChoices) { choice in
                    Text(choice.menuLabel).tag(choice.id).selectionDisabled(!choice.isAssignable)
                }
            }
            .labelsHidden()
            .task { await AssignableAgents.shared.refresh() }
            if let duePick { dueRow(duePick) }
            Divider()
            Button(NSLocalizedString("mac.list_default", comment: "")) {
                priorityOverride = nil
                assigneeOverride = nil
                duePick?.wrappedValue = .listDefault
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}
#endif
