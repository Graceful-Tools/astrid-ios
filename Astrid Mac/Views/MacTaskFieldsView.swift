//  MacTaskFieldsView.swift
//  Astrid for Mac — a task's editable fields. ONE implementation.
//
//  The detail panel and the board's inline card editor both render this. They
//  used to be separate bodies with separate state and separate save paths, and
//  they drifted exactly as you'd expect: when the detail's date control was
//  rebuilt to match iOS, the board kept the old on/off toggle, and the board's
//  "Who" row was a plain system Picker while the detail had faces. Density is a
//  parameter; the fields are not.
//
//  MacTaskFields states which rows exist; MacTaskFieldsTests pins it.

#if os(macOS)
import SwiftUI

struct MacTaskFieldsView: View {
    let task: Task
    var density: MacTaskFields.Density = .detail
    /// The board card already draws the title on the card face.
    var showsTitle: Bool = true
    /// View-only for this user (`MacTaskDetailAccess`, ADEV-1049): the rows iOS's view-only detail
    /// shows, as text or disabled, and no control that writes.
    var isReadOnly: Bool = false

    @StateObject private var taskService = TaskService.shared
    @StateObject private var listService = ListService.shared
    /// One editor at a time, one save rule (55010e29).
    @StateObject private var editing = EditingSession()
    private static let titleEditor: EditorID = "mac.fields.title"
    private static let notesEditor: EditorID = "mac.fields.notes"

    @FocusState private var titleFocused: Bool
    @FocusState private var notesFocused: Bool

    @State private var title = ""
    @State private var notes = ""
    @State private var priority: Task.Priority = .none
    /// The last priority this panel WROTE, as opposed to the one it was handed. Nil until it
    /// writes one, so the first tap always goes through even when it lands on the value already
    /// shown (task e761d369).
    @State private var lastWrittenPriority: Task.Priority?
    @State private var hasDue = false
    @State private var due = Date()
    @State private var isAllDay = false
    @State private var repeating: Task.Repeating = .never
    @State private var customPattern: CustomRepeatingPattern?
    @State private var members: [ListMember] = []
    /// Drives the list popover, so the "focus lists" shortcut can open it. The
    /// detail used to route that key at the DATE area, because there was no
    /// lists editor to send it to.
    @State private var showListPicker = false
    /// The description reads as text until clicked (iOS/web parity).
    @State private var editingNotes = false

    var body: some View {
        VStack(alignment: .leading, spacing: density.rowSpacing) {
            ForEach(Array(MacTaskFields.rows(showsTitle: showsTitle,
                                             isInProject: isInProject,
                                             hasOccurrenceLinks: !occurrenceLinks.isEmpty,
                                             refused: TaskCapabilities.refused(
                                                listIds: task.listIds ?? [], lists: listService.lists),
                                             isReadOnly: isReadOnly,
                                             hasDueDate: hasDue,
                                             hasDescription: MacTaskFields.descriptionDisplay(notes) != .placeholder)
                                .enumerated()),
                    id: \.offset) { _, row in
                fieldRow(row)
            }
            // A GitHub board's project fields, one row each; none off a board (AITD-491).
            MacTaskProjectFieldsRows(task: task, isReadOnly: isReadOnly)
            // Goals, estimate and Pending results; nothing where the project has none (ADEV-323).
            MacTaskGoalSignalsRows(task: task, isReadOnly: isReadOnly)
        }
        .macTextSelection()
        .task(id: task.id) { await load() }
        // A description written elsewhere — the decision composer appends to it (ADEV-243) — shows
        // here unless you are mid-edit.
        .onChange(of: task.description) { _, description in
            if !editingNotes { notes = description }
        }
        .onDisappear { saveNotes() }
        // Field-focus bare keys (d/i/s/c) for the fields this view owns (9a60b697).
        .onChange(of: MacAppModel.shared.shortcutRequest) { _, req in
            // A reader has no field to focus (ADEV-1049).
            guard !isReadOnly, let req, case .focus(let field) = req.kind else { return }
            switch field {
            case .description:
                // The editor only EXISTS once the row is in edit mode now, so the
                // shortcut has to open it before asking for focus.
                editingNotes = true
                notesFocused = true
            case .lists:       showListPicker = true
            case .date:        if !hasDue { hasDue = true; saveDue() }
            case .comment:     break   // the detail owns the comment field
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ row: MacTaskFieldRow) -> some View {
        switch row {
        case .title:
            titleRow
        case .when:
            // A reader sees the date, time and repeat; the chips do not open (ADEV-1049).
            labeled(icon: "calendar", NSLocalizedString("tasks.when", comment: "")) {
                whenRow.disabled(isReadOnly)
            }
        case .lists:
            labeled(icon: "list.bullet",
                    NSLocalizedString("navigation.lists", comment: "Lists")) { listsRow.disabled(isReadOnly) }
        case .description:
            descriptionRow
        case .priority:
            // Only reached in list mode — `MacTaskFields.rows` omits it in project mode,
            // where the leading control already depicts priority as its colour.
            // Marked with "!!!" rather than a flag (task c8a1ff51): the marks are the
            // vocabulary the app already uses for priority in rows, quick add and the board,
            // so the row is recognisable without reading its label.
            labeled(glyph: PriorityGlyph.rowIcon,
                    NSLocalizedString("tasks.priority", comment: "Priority")) { priorityRow }
        case .assignee:
            labeled(icon: "person.crop.circle",
                    NSLocalizedString("tasks.assignee", comment: "Assignee")) { assigneeRow }
        case .projectState:
            // Only reached in list mode, and only for a task that has a board column at all —
            // `MacTaskFields.rows` decides both (AITD-327).
            labeled(icon: "square.grid.2x2",
                    NSLocalizedString("board.project_state", comment: "")) { projectStateRow }
        case .blockers:
            // Only reached for a task on a board — `MacTaskFields.rows` decides (AITD-430).
            // A reader's row asks the rule again once its blockers load, and draws nothing while
            // there are none (ADEV-1049) — so it carries its own label.
            MacTaskBlockersRow(task: task, isInProject: isInProject, isReadOnly: isReadOnly) { chips in
                labeled(icon: "hourglass", NSLocalizedString("tasks.waitingOn.label", comment: "")) { chips }
            }
        case .occurrences:
            // Only reached for a task in an occurrence chain — `MacTaskFields.rows` decides (AITD-491).
            labeled(icon: "repeat", NSLocalizedString("tasks.occurrences.label", comment: "")) {
                MacTaskOccurrencesRow(links: occurrenceLinks)
            }
        }
    }

    /// The occurrences on either side of this task, by the rule iOS shares.
    private var occurrenceLinks: TaskOccurrenceLinks {
        TaskOccurrences.links(for: task, in: taskService.tasks)
    }

    /// Does this task have a board column? Asked of the shared rule, not spelled here, so the
    /// row and the board cannot disagree about what a project task is.
    private var isInProject: Bool {
        isTaskInProject(task, lists: listService.lists)
    }

    /// The SAME chips the leading control's popover offers, so the two surfaces cannot come to
    /// disagree about which states exist or what moving to one does — the move goes through
    /// the core's board move either way (ASTRID.md §0 rule 8).
    private var projectStateRow: some View {
        MacProjectStateSection(task: task, onMoved: {})
    }

    // MARK: - Priority and assignee, as rows (list mode only — task 729a190e)

    /// The SAME pickers the leading control's popover uses, built the same way, so the two
    /// layouts cannot drift into offering different choices for the same field.
    ///
    /// `onSelect` rather than watching the binding, for the reason task a6cd1367 recorded:
    /// a tap that picks the value the task already has changes nothing to observe, so a
    /// value-watcher swallows it and the control sits there looking dead.
    private var priorityRow: some View {
        MacPriorityPicker(selection: $priority, onSelect: { savePriority($0) })
    }

    private var assigneeRow: some View {
        MacAssigneePicker(
            task: task,
            priority: priority,
            onSelect: { setAssignee($0) }
        )
    }

    // MARK: - Title + the control that holds priority, assignee and completion

    @ViewBuilder
    private var titleRow: some View {
        if isReadOnly {
            // iOS's view-only detail: the title as text, and no leading control — it holds
            // priority, assignee and Complete, none of which a reader may write (ADEV-1049).
            Text(title)
                .macFont(MacTypography.detailTitle)
                .strikethrough(task.completed)
                .foregroundStyle(titleColour)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("taskDetail.title")
        } else {
            editableTitleRow
        }
    }

    /// One colour for the title, read or edited.
    private var titleColour: Color { task.completed ? Theme.textMuted : Theme.textPrimary }

    private var editableTitleRow: some View {
        // Top-aligned now that the title wraps (task 4ce4baf9): centred, a three-line title
        // would leave the checkbox floating beside its middle line. The control belongs beside
        // the FIRST line, where the title starts. At 19pt against a 14pt line this shifts the
        // one-line case by about a point.
        HStack(alignment: .top, spacing: MacDetailRowMetrics.columnGap) {
            MacLeadingControlButton(
                task: task,
                priority: $priority,
                members: members,
                surface: .detail,
                onPriority: { savePriority($0) },
                onAssignee: { setAssignee($0) },
                onToggleComplete: { setCompleted(!task.completed) }
            )
            // `labelsHidden()`: inside a Form, macOS renders a TextField's first argument
            // as a leading label — the stray "Title" prefix on the detail header (4a3360c3).
            // `axis: .vertical` so a long title WRAPS (task 4ce4baf9). A plain TextField is
            // one line forever, so the title scrolled sideways inside a 380pt panel — the one
            // screen whose job is to show everything about a task was the one place its own
            // name could not be read. Return still submits; Shift-Return is the newline.
            TextField(NSLocalizedString("mac.title", comment: ""), text: $title, axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.plain)
                .macFont(MacTypography.detailTitle)
                .macTextSelection()
                .strikethrough(task.completed)
                .foregroundStyle(titleColour)
                .focused($titleFocused)
                .onSubmit(saveTitle)
                .accessibilityIdentifier("taskDetail.title")   // the Mac E2E journeys (AITD-529)
                // Resign-to-save, like every other editor (55010e29).
                .onChange(of: titleFocused) { _, focused in
                    if focused { editing.begin(Self.titleEditor) }
                    else { editing.end(Self.titleEditor); saveTitle() }
                }
        }
    }

    // MARK: - When

    private var whenRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The SHARED wrapping layout iOS uses: the controls stay on one line
            // while they fit and wrap when they do not. The Mac used to force a
            // minimum width on each so all three would fit one line, which is
            // exactly what truncated the date to "Sat, Aug 15,…".
            FlowLayout(spacing: MacTaskFields.chipSpacing, rowSpacing: 6) {
                ForEach(Array(TaskWhenRowLayout.controls(hasDate: hasDue)
                    .enumerated()), id: \.offset) { _, control in
                    whenControl(control)
                }
            }
        }
    }

    @ViewBuilder
    private func whenControl(_ control: TaskWhenControl) -> some View {
        switch control {
        case .date:
            MacDueDatePicker(date: dueDateBinding, isAllDay: $isAllDay) { saveDue() }
        case .time:
            MacDueTimePicker(due: $due, isAllDay: $isAllDay) { saveDue() }
        case .repeatPattern:
            MacRepeatPicker(repeating: $repeating, customPattern: $customPattern,
                            dueDate: hasDue ? due : nil, isAllDay: isAllDay) {
                saveRepeat()
            }
        }
    }

    /// The list's default time of day, if it has one.
    private var listDefaultTimeOfDay: (hour: Int, minute: Int)? {
        (task.listIds ?? [])
            .compactMap { listService.listsById[$0]?.defaultDueTime }
            .compactMap { ListQuickAddDefaults.timeOfDay($0) }
            .first
    }

    private var dueDateBinding: Binding<Date?> {
        Binding(
            get: { hasDue ? due : nil },
            set: { newValue in
                if let newValue {
                    // FIRST date on this task: the time comes from the LIST's default,
                    // not the clock. `due` starts at Date(), so dating a task at 4pm
                    // was making it due at 4pm — the shared ListQuickAddDefaults is what
                    // iOS resolves this from.
                    if !hasDue, let time = listDefaultTimeOfDay {
                        let day = isAllDay ? MacWhenDate.localDay(ofAllDay: newValue) : newValue
                        due = Calendar.current.date(bySettingHour: time.hour,
                                                    minute: time.minute,
                                                    second: 0,
                                                    of: day) ?? newValue
                        isAllDay = false
                    } else {
                        due = newValue
                    }
                    hasDue = true
                } else {
                    hasDue = false
                    // Clearing the date clears the repeat too — matching iOS, and because
                    // a repeat with no date to repeat from produces phantom rollovers.
                    repeating = .never
                    customPattern = nil
                }
            }
        )
    }

    // MARK: - Lists

    private var listsRow: some View {
        MacListPicker(
            selectedIds: task.listIds ?? [],
            lists: listService.lists,
            onToggle: { listId in
                setLists(MacTaskFields.toggling(listId: listId, in: task.listIds ?? []))
            },
            isPresented: $showListPicker
        )
    }

    // MARK: - Description

    /// Read until you click it, then an editor that GROWS instead of scrolling.
    ///
    /// It used to be a permanently-live TextEditor with a fixed minimum height:
    /// an empty task showed an editing box with a scrollbar, and a long
    /// description scrolled inside a 70pt window rather than taking the room the
    /// panel had. iOS and web both read as text and become editable on tap.
    private var descriptionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(NSLocalizedString("tasks.description", comment: ""))
                .macFont(MacTypography.label)
                .foregroundStyle(Theme.textMuted)

            // A reader reads it, and a click does not open an editor (ADEV-1049). The row is only
            // offered to a reader when there is a description (`MacTaskFields.rows`).
            if editingNotes && !isReadOnly {
                ZStack(alignment: .topLeading) {
                    // A clear copy of the text sizes the row, so the editor is
                    // always exactly as tall as its content — which is what
                    // removes the scrollbar rather than just hiding it.
                    Text(notes.isEmpty ? " " : notes)
                        .macFont(MacTypography.detailBody)
                        .foregroundStyle(.clear)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TextEditor(text: $notes)
                        .macFont(MacTypography.detailBody)
                        .macTextSelection()
                        .scrollDisabled(true)
                        .scrollContentBackground(.hidden)
                        .focused($notesFocused)
                }
                .frame(minHeight: MacDescriptionRow.minEditorHeight)
                .background(Theme.bgSecondary, in: RoundedRectangle(cornerRadius: 6))
                .onChange(of: notesFocused) { _, focused in
                    if focused {
                        editing.begin(Self.notesEditor)
                    } else {
                        editing.end(Self.notesEditor)
                        saveNotes()
                        editingNotes = false
                    }
                }
            } else {
                // A click anywhere starts editing — but not as a Button: a traffic-light grid in
                // the description has controls of its own (Full screen) and scrolls sideways, and
                // a Button's label swallows its children's clicks. A tap gesture yields to them
                // (AITD-659); it is still a button to VoiceOver.
                Group {
                    switch MacTaskFields.descriptionDisplay(notes) {
                    case .body(let text):
                        // Rendered when you are LOOKING at it; the editor above stays
                        // plain text, because what you edit has to be the characters you
                        // typed (task f5520874).
                        MacMarkdownText(source: text)
                            .textSelection(.enabled)
                    case .placeholder:
                        Text(NSLocalizedString("mac.click_add_description", comment: ""))
                            .macFont(MacTypography.detailBody)
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: beginEditingNotes)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(isReadOnly ? [] : .isButton)
                .accessibilityAction { beginEditingNotes() }
                .macPointingHand()
            }
        }
    }

    private func beginEditingNotes() {
        guard !isReadOnly else { return }
        editingNotes = true
        notesFocused = true
    }

    // MARK: - Row chrome

    /// An icon in the checkbox's column, then content starting where the title
    /// text starts. See MacDetailRowMetrics.
    /// A row marked with TEXT rather than an SF Symbol, for the one field where no symbol says
    /// the right thing (task c8a1ff51).
    @ViewBuilder
    private func labeled<V: View>(glyph: String,
                                  _ accessibilityLabel: String,
                                  @ViewBuilder _ content: () -> V) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MacDetailRowMetrics.columnGap) {
            Text(glyph)
                .macFont(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textMuted)
                .frame(width: MacDetailRowMetrics.leadingColumnWidth)
                .accessibilityLabel(accessibilityLabel)
            content()
            Spacer(minLength: 0)
        }
    }

    private func labeled<V: View>(icon: String,
                                  _ accessibilityLabel: String,
                                  @ViewBuilder _ content: () -> V) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MacDetailRowMetrics.columnGap) {
            // `Text(Image(…))` rather than a bare Image: only Text participates in
            // firstTextBaseline alignment.
            Text(Image(systemName: icon))
                .macFont(.system(size: 12))
                .foregroundStyle(Theme.textMuted)
                .frame(width: MacDetailRowMetrics.leadingColumnWidth)
                .accessibilityLabel(accessibilityLabel)
            content()
            Spacer(minLength: 0)
        }
    }

    // MARK: - load + save

    private func load() async {
        title = task.title
        notes = task.description
        priority = task.priority
        // A different task: nothing has been written for THIS one yet.
        lastWrittenPriority = nil
        isAllDay = task.isAllDay
        repeating = task.repeating ?? .never
        customPattern = task.repeatingData
        if let d = task.dueDateTime { hasDue = true; due = d } else { hasDue = false }
        if let listId = task.listIds?.first {
            try? await ListMemberService.shared.fetchMembers(listId: listId)
            members = ListMemberService.shared.membersByList[listId] ?? []
        }
    }

    private func saveTitle() {
        guard let trimmed = MacTaskTitleEdit.titleToSave(draft: title, current: task.title) else { return }
        AppActions.perform("Save title") {
            _ = try await taskService.updateTask(taskId: task.id, title: trimmed, task: task)
        }
    }

    private func saveNotes() {
        guard notes != task.description else { return }
        AppActions.perform("Save notes") {
            _ = try await taskService.updateTask(taskId: task.id, description: notes, task: task)
        }
    }

    /// Optimistic first, then the write in the background — and the write is SKIPPED only when
    /// it would repeat the last value this panel actually wrote (task e761d369).
    ///
    /// It used to compare against `task.priority`, the snapshot the panel opened with, so
    /// tapping back to that value after changing it wrote nothing: the button lit up, the
    /// server kept the previous tap, and the next refresh pulled it back. Which taps that
    /// swallowed depended on what the priority was when the panel opened, so it read as random.
    private func savePriority(_ newValue: Task.Priority) {
        priority = newValue
        guard MacPriorityWrite.shouldWrite(tapped: newValue, lastWritten: lastWrittenPriority) else { return }
        lastWrittenPriority = newValue
        AppActions.perform("Save priority") {
            _ = try await taskService.updateTask(taskId: task.id, priority: newValue.rawValue, task: task)
        }
    }

    private func setAssignee(_ userId: String?) {
        AppActions.perform("Assign task") {
            _ = try await taskService.updateTask(taskId: task.id, assigneeId: userId ?? "", task: task)
        }
    }

    private func setLists(_ listIds: [String]) {
        AppActions.perform("Save lists") {
            _ = try await taskService.updateTask(taskId: task.id, listIds: listIds, task: task)
        }
    }

    private func saveDue() {
        // hasDue OFF sends Date.distantPast (the shared clear sentinel).
        AppActions.perform("Save due date") {
            _ = try await taskService.updateTask(
                taskId: task.id,
                dueDateTime: MacTaskDetailUpdate.dueDateArg(hasDue: hasDue, due: due),
                isAllDay: isAllDay, task: task)
        }
    }

    /// Custom opens the editor (persist happens on Save); everything else saves now.
    private func handleRepeatChange() {
        if repeating == .custom {
            // The repeat picker owns the custom editor now, so reaching Custom
            // here means a pattern already exists.
            saveRepeat()
        } else {
            customPattern = nil
            saveRepeat()
        }
    }

    private func saveRepeat() {
        AppActions.perform("Save repeat") {
            _ = try await taskService.updateTask(taskId: task.id,
                                                 repeating: repeating.rawValue,
                                                 repeatingData: customPattern,
                                                 task: task)
        }
    }

    private func setCompleted(_ value: Bool) {
        // Surface failures instead of swallowing them — a silently failing completion
        // is indistinguishable from a dead checkbox (652edb22).
        AppActions.perform("Complete task") {
            _ = try await TaskService.shared.completeTask(id: task.id, completed: value, task: task)
        }
    }
}
#endif
