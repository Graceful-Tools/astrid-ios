//  QuickAddPickerSheet.swift
//  The priority and assignee picker quick add opens from its checkbox, moved out of
//  QuickAddTaskView so that file stays under its size ceiling (AITD-491).

import SwiftUI

// MARK: - Quick Add Picker Sheet

/// Sheet for selecting priority and assignee when adding a task
struct QuickAddPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authManager: AuthManager

    @Binding var selectedPriority: Task.Priority
    @Binding var selectedAssigneeId: String?
    let colorScheme: ColorScheme
    @ThemedPalette private var palette
    var listIds: [String]? = nil
    /// A project's lists, for the List row (ADEV-927): the core's choices when it offers the row
    /// (`ProjectViewRule.NewTask.listRow`, ADEV-933); empty outside a project or when not offered.
    var listChoices: [TaskList] = []
    /// The list the task is going to, which the picker shows.
    var chosenListId: String? = nil
    var onChooseList: ((String) -> Void)? = nil
    /// The Due row (ADEV-962): drawn when the core's composer offers it. `dueDate` is the date the
    /// next task gets (the pick, else the list's default); setting it is the person's pick.
    var offersDue = false
    var dueDate: Binding<Date?> = .constant(nil)
    var dueIsAllDay = true

    /// The agents every picker offers, asked of the server when the sheet opens (ADEV-1123).
    @ObservedObject private var assignableAgents = AssignableAgents.shared
    /// The last answer the core gave, drawn while a new question is out.
    @State private var lastAnswer: AssigneeAnswer?
    @ObservedObject private var assigneePicks = AssigneePicks.shared

    /// A board that refuses a priority (AITD-491) is not offered one: the new task would drop it.
    private var offersPriority: Bool {
        TaskCapabilities.allows(.priority, listIds: listIds ?? [], lists: ListService.shared.lists)
    }

    /// What the Who row asks the core: the destination list, the agents and who is signed in —
    /// the question task details asks (ADEV-953).
    private var question: AssigneeQuestion {
        AssigneeQuestion(listIds: listIds ?? [], agents: assignableAgents.offered(on: listIds ?? []),
                         currentUser: authManager.currentUser)
    }

    /// Who the task can go to, in order — astrid-core's `assigneeOptions` (CONTRACTS D47): agents,
    /// then you, then everyone by name. Built here in Swift until ADEV-953.
    private var answer: AssigneeAnswer? { AssigneePicks.answer(question) ?? lastAnswer }

    /// The rows drawn, in order (ADEV-927): List, Who, Priority, as the task details mark them.
    private var rows: [QuickAddSheetRows.Row] {
        QuickAddSheetRows.rows(
            offersList: !listChoices.isEmpty && onChooseList != nil,
            offersWho: authManager.isAuthenticated,
            offersPriority: offersPriority,
            offersDue: offersDue)
    }

    var body: some View {
        // Use VStack instead of ScrollView to allow swipe-down-to-dismiss gesture; the Who list
        // scrolls inside its own row.
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                rowView(row)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.spacing16)
        .padding(.top, Theme.spacing8)
        .pickerSheetGround()
        .task { if authManager.isAuthenticated { await assignableAgents.refresh() } }
        .task(id: listIds) { if authManager.isAuthenticated { await assignableAgents.refresh(on: listIds ?? []) } }
        .task(id: question) {
            await AssigneePicks.ask(question)
            if let answer = AssigneePicks.answer(question) { lastAnswer = answer }
        }
    }

    /// One row the way the task details draw it: the field's mark on the left, its choices to the
    /// right (`TwoColumnRow`, the details' own component).
    @ViewBuilder
    private func rowView(_ row: QuickAddSheetRows.Row) -> some View {
        switch row {
        case .list:
            if let onChooseList {
                TwoColumnRow(label: NSLocalizedString("lists.list", comment: ""),
                             icon: row.mark.symbolName, glyph: row.mark.glyphText) {
                    listPicker(onChooseList)
                }
            }
        case .who:
            TwoColumnRow(label: NSLocalizedString("tasks.assignee", comment: ""),
                         icon: row.mark.symbolName, glyph: row.mark.glyphText, alignment: .top) {
                assigneeList
            }
        case .priority:
            TwoColumnRow(label: NSLocalizedString("tasks.priority", comment: ""),
                         icon: row.mark.symbolName, glyph: row.mark.glyphText) {
                // The details' own editor, spread across the row (ADEV-959). Every tap chooses and
                // closes the sheet, the current priority included.
                PriorityEditor(selection: selectedPriority, layout: .quickAdd) { priority in
                    let impact = UIImpactFeedbackGenerator(style: .light)
                    impact.impactOccurred()
                    selectedPriority = priority
                    dismiss()
                }
            }
        case .due:
            TwoColumnRow(label: NSLocalizedString("tasks.when", comment: ""),
                         icon: row.mark.symbolName, glyph: row.mark.glyphText) {
                // The details' own date control and its sheet, the shared DueEditor (ADEV-959).
                // A pick sets the next task's date and leaves this sheet open for the other rows.
                InlineDatePicker(label: NSLocalizedString("tasks.due_date", comment: ""),
                                 date: dueDate, showLabel: false, isAllDay: dueIsAllDay)
            }
        }
    }

    /// Who: unassigned, then the members and agents. Scrolls for a large team.
    private var assigneeList: some View {
        ScrollView {
            // The task details' own Who editor, in quick add's layout (ADEV-959). Every tap
            // chooses and closes the sheet.
            AssigneeEditor(rows: AssigneeRow.rows(answer, currentUserId: authManager.currentUser?.id),
                           layout: .quickAdd,
                           isSelected: { $0.userId == selectedAssigneeId },
                           onPick: { row in
                               UIImpactFeedbackGenerator(style: .light).impactOccurred()
                               selectedAssigneeId = row.userId
                               dismiss()
                           })
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The List row's menu: the project's lists, on the one the task is going to. Choosing one
    /// keeps the sheet open — that list's own priority and assignee defaults come in below it.
    ///
    /// A `Menu` with its own label rather than a `.menu` Picker: the system picker sizes itself to
    /// the name and wrapped "Astrid iOS To-do" onto two lines (ADEV-927). This label fills the row,
    /// keeps the name on one line, and puts the chevron at the row's right edge.
    private func listPicker(_ onChoose: @escaping (String) -> Void) -> some View {
        let selectedId = chosenListId ?? listChoices.first?.id ?? ""
        let selected = listChoices.first { $0.id == selectedId }
        return Menu {
            Picker(selection: Binding(
                get: { selectedId },
                set: { id in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onChoose(id)
                }
            )) {
                ForEach(listChoices) { list in
                    Text(verbatim: list.name).tag(list.id)
                }
            } label: {
                Text(NSLocalizedString("lists.list", comment: ""))
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Theme.spacing8) {
                if let selected {
                    ListImageView(list: selected)
                }
                Text(verbatim: selected?.name ?? "")
                    .font(Theme.Typography.body())
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Theme.spacing8)
                Image(systemName: "chevron.up.chevron.down")
                    .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(NSLocalizedString("lists.list", comment: "")))
        .accessibilityValue(Text(verbatim: selected?.name ?? ""))
        .accessibilityIdentifier("quickAdd.listPicker")
    }

}
