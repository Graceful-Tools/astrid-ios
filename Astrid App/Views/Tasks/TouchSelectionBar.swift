//  TouchSelectionBar.swift
//  What stands where quick add does while tasks are selected (ADEV-1327): how many, a way out,
//  Delete, and the quick set for all of them. The sheet is the task details' own rows with the
//  selected tasks where the title goes.

#if os(iOS)
import SwiftUI

struct TouchSelectionBar: View {
    @Binding var selection: TouchSelection
    let rows: [Task]

    @State private var showingQuickSet = false
    @ThemedPalette private var palette

    private var count: Int { selection.ids.count }

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            iconButton("xmark", label: NSLocalizedString("selection.touch.deselect_all", comment: ""),
                       color: palette.textSecondary, identifier: "selection.clear") { selection.clear() }

            Button { showingQuickSet = true } label: {
                HStack(spacing: Theme.spacing8) {
                    Text(TouchSelection.countLabel(count))
                        .foregroundColor(palette.textPrimary)
                    Spacer(minLength: 0)
                    Text(NSLocalizedString("actions.edit", comment: ""))
                        .foregroundColor(palette.accentInk)
                }
                .font(Theme.Typography.body())
                .padding(Theme.spacing12)
                .background(palette.bgSecondary)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("selection.edit")

            iconButton("trash", label: String(format: NSLocalizedString("selection.touch.delete", comment: ""), count),
                       color: palette.errorInk, identifier: "selection.delete") { selection.askToDelete(rows: rows) }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
        .background(QuickAddBarGround())
        .modifier(QuickAddOuterChrome(boardFooterStyle: false))
        .sheet(isPresented: $showingQuickSet) {
            BulkQuickSetSheet(tasks: selection.tasks(in: rows),
                              onDone: { showingQuickSet = false },
                              onCompleted: { showingQuickSet = false; selection.clear() })
        }
    }

    private func iconButton(_ symbol: String, label: String, color: Color, identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.Typography.headline())
                .foregroundColor(color)
                .frame(width: AstridTokens.Size.Comfortable.leadingControl,
                       height: AstridTokens.Size.Comfortable.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
    }
}

/// The quick set for every selected task: who, when, priority, lists and project state, in the
/// details' order and drawn by the details' own controls. It stays open, so several can be set.
struct BulkQuickSetSheet: View {
    let tasks: [Task]
    let onDone: () -> Void
    let onCompleted: () -> Void

    @ObservedObject private var listService = ListService.shared
    @ThemedPalette private var palette
    @State private var assigneeId: String?
    @State private var due: Date?
    @State private var listIds: [String]

    /// How many titles the head of the sheet names before "+N".
    private static let titlesShown = 3

    init(tasks: [Task], onDone: @escaping () -> Void, onCompleted: @escaping () -> Void) {
        self.tasks = tasks
        self.onDone = onDone
        self.onCompleted = onCompleted
        let common = BulkQuickSet(tasks)
        _assigneeId = State(initialValue: common.assigneeId)
        _due = State(initialValue: common.due)
        _listIds = State(initialValue: common.listIds)
    }

    private var common: BulkQuickSet { BulkQuickSet(tasks) }
    private var mixed: String { NSLocalizedString("tradeoff.mixed", comment: "") }

    /// A board that refuses a field (AITD-491) is not offered it.
    private func offers(_ capability: TaskCapabilities.Control) -> Bool {
        tasks.allSatisfy { TaskCapabilities.allows(capability, listIds: $0.listIds ?? [], lists: listService.lists) }
    }

    var body: some View {
        let common = common
        PickerSheet(title: TouchSelection.countLabel(tasks.count), onClose: onDone) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                titles
                Divider()
                fields(common)
                Divider()
                MarkDoneQuickSetRow(completed: common.allCompleted, priority: (common.priority ?? Task.Priority.none).rawValue,
                                    repeating: false, note: completionNote) {
                    TouchSelection.complete(tasks, completed: !common.allCompleted)
                    onCompleted()
                }
                .padding(.horizontal, Theme.spacing16)
            }
            .padding(.vertical, Theme.spacing16)
        }
        .keyboardAwareModal(detents: [.fraction(QuickAddSheetRows.openHeightFraction), .large])
        .presentationDragIndicator(.visible)
        // The tasks changed, here or on another device: show what they share now.
        .onChange(of: common) { _, now in
            assigneeId = now.assigneeId
            due = now.due
            listIds = now.listIds
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            ForEach(tasks.prefix(Self.titlesShown)) { task in
                Text(task.title)
                    .font(Theme.Typography.body())
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
            }
            if tasks.count > Self.titlesShown {
                Text(verbatim: "+\(tasks.count - Self.titlesShown)")
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textSecondary)
            }
        }
        .padding(.horizontal, Theme.spacing16)
    }

    @ViewBuilder private func fields(_ common: BulkQuickSet) -> some View {
        TwoColumnRow(label: NSLocalizedString("tasks.assignee", comment: ""), icon: TaskFieldMark.who.symbolName) {
            InlineAssigneePicker(label: NSLocalizedString("tasks.assignee", comment: ""),
                                 assigneeId: $assigneeId, taskListIds: common.listIds, taskId: nil,
                                 availableLists: listService.lists,
                                 onSave: { [tasks] picked in TouchSelection.setAssignee(picked, on: tasks) },
                                 showLabel: false, emptyText: common.assigneeDiffers ? mixed : nil)
        }
        if offers(.dueDate) {
            TwoColumnRow(label: NSLocalizedString("tasks.when", comment: ""), icon: TaskFieldMark.when.symbolName) {
                InlineDatePicker(label: NSLocalizedString("tasks.due_date", comment: ""), date: $due,
                                 showLabel: false, isAllDay: common.isAllDay,
                                 emptyText: common.dueDiffers ? mixed : nil,
                                 onPick: { TouchSelection.setDue($0, on: tasks) })
            }
        }
        if offers(.priority) {
            TwoColumnRow(label: NSLocalizedString("tasks.priority", comment: ""), glyph: TaskFieldMark.priority.glyphText) {
                PriorityEditor(selection: common.priority ?? Task.Priority.none, isMixed: common.priority == nil) { picked in
                    Haptics.impact(.light)
                    TouchSelection.setPriority(picked, on: tasks)
                }
            }
        }
        TwoColumnRow(label: NSLocalizedString("navigation.lists", comment: ""), icon: TaskFieldMark.lists.symbolName) {
            InlineListsPicker(label: NSLocalizedString("navigation.lists", comment: ""), selectedListIds: $listIds,
                              availableLists: listService.lists,
                              onSave: { TouchSelection.setLists(shared: common.listIds, chosen: listIds, on: tasks) },
                              showLabel: false)
        }
        if let first = tasks.first, BulkQuickSet.sharedProjectId(tasks, lists: listService.lists) != nil {
            TwoColumnRow(label: NSLocalizedString("board.project_state", comment: ""), icon: "square.grid.2x2") {
                ProjectStateQuickPicker(task: first, onMoved: {}, marksCurrent: common.sharesStatus,
                                        onChoose: { TouchSelection.move(tasks, toColumn: $0.id) })
            }
        }
    }

    /// Whose the first task that is not yours is, so the tap is never a blind one (ADEV-70).
    private var completionNote: String? {
        guard let other = tasks.first(where: {
            TaskLeadingControl.completionNeedsConfirmation(assigneeId: $0.assigneeId,
                                                           currentUserId: AuthManager.shared.userId,
                                                           completed: $0.completed)
        }) else { return nil }
        return MarkDoneQuickSet.note(needsConfirmation: true,
                                     assigneeLabel: CompletionConfirmation.assigneeLabel(for: other))
    }
}
#endif
