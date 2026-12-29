//  MacQuickAddBar.swift
//  Astrid for Mac — the Add-a-task bar, shared by the list column and every board column
//  (Task AITD-431).
//
//  It lived inside MacRootView as `quickAddBar`, and the board had a second way to add: a bare
//  "+ Add task" TextField at the foot of each column, with no list defaults, no smart parsing, no
//  defaults picker and no ⊕. The board then ALSO drew the list's bar under the whole board
//  (e466eab8), so there were two boxes that disagreed about what a new task would be. One view
//  now serves both; a board column passes its column, and the card is born in it.

#if os(macOS)
import AstridCore
import SwiftUI

struct MacQuickAddBar: View {
    enum Style {
        /// The list column's floating card — lifted, with a row's outer margins.
        case list
        /// Inside a board column — the same card, fitted to the column.
        case boardColumn
    }

    /// The list selection it adds into (`nil` = nothing selected).
    let selectedListId: String?
    /// My Tasks or a saved filter: not a real list, so never attached as a list id.
    let selectionIsVirtual: Bool
    /// The real list behind the selection, whose defaults the new task takes.
    let list: TaskList?
    /// Set on a board: the column the card should be born in, role and all (AITD-328).
    var column: ProjectBoardColumn? = nil
    var style: Style = .list
    /// Where the card sits, so its lift shadow falls away from the rows: the list column's rule
    /// unless the caller places it elsewhere (the project view's bar trails, ADEV-828).
    var placement: MacAddTaskBar.Placement = MacAddTaskBar.placement
    /// Whether the caret belongs here right now (MacAddTaskBar.shouldTakeFocus), re-asked on
    /// appear and whenever `focusKey` changes.
    var takesFocus = false
    var focusKey: String = ""
    /// ⊕ adds the task AND opens it where the core's composer opens one (a list; ADEV-962, as
    /// iOS); Return just adds.
    var onOpen: ((Task) -> Void)? = nil
    /// A project's lists, offered in the defaults popover (ADEV-927); empty outside a project.
    /// The caller owns the choice and passes the chosen list back in as `list`.
    var listChoices: [TaskList] = []
    var onChooseList: ((String) -> Void)? = nil

    @ObservedObject private var auth = AuthManager.shared
    @ObservedObject private var memberService = ListMemberService.shared
    /// Who the popover offers is astrid-core's `assigneeOptions` (ADEV-953), as task details'.
    @ObservedObject private var assigneePicks = AssigneePicks.shared
    /// The agents every picker offers; the popover asks for them as it opens (ADEV-1123).
    @ObservedObject private var assignableAgents = AssignableAgents.shared
    /// The add row's control grows with the text, in step with the rows above it (ADEV-406).
    @Environment(\.macTextScale) private var textScale
    @State private var draftTitle = ""
    /// Priority the user picked on the checkbox for the NEXT task. nil = follow the list's default
    /// (iOS behaves the same: the checkbox shows the default and can override it).
    @State private var draftPriorityOverride: Int?
    @State private var draftAssigneeOverride: String?      // "" = explicitly no one
    /// The Due row's pick for the NEXT task (ADEV-962), as iOS's sheet keeps it.
    @State private var draftDuePick: ListQuickAddDefaults.DuePick = .listDefault
    @State private var showDraftDefaults = false
    @FocusState private var focused: Bool
    // Voice add (ADEV-796): on-device dictation into the field, the iOS recorder and rules.
    @AppStorage(VoiceAdd.enabledKey) private var voiceAddEnabled = true
    @StateObject private var voiceRecorder = VoiceAddRecorder()
    /// What the field held when listening started; the words follow it. Nil when not dictating,
    /// so a result arriving after the task was added cannot refill the cleared field.
    @State private var dictationBase: String?
    @State private var voiceFailure: VoiceAddRecorder.Failure?

    var body: some View {
        // iOS QuickAddTaskView layout (task 022701f3): checkbox on the LEFT, the bordered input in
        // the middle, and the add ⊕ on the RIGHT — the + used to be a decoration inside the field
        // on the left, with no way to commit by clicking. The surface stays themed (chrome silver
        // on Ocean, black on Dark) with a lift shadow, matching 5b41942a.
        let bar = HStack(alignment: .center, spacing: style == .list ? 12 : 8) {
            // The leading control mirrors a task ROW: the priority-coloured checkbox for the
            // defaults this task will get, or the assignee's avatar when it is going to someone
            // else. Tapping it opens the override picker.
            //
            // NOTE: this is a plain view + tap, NOT a `Menu` with a custom label — that collapsed
            // the label and the checkbox disappeared from the add row entirely.
            Group {
                if let assignee = draftAssignee {
                    MacAssigneeAvatar(user: assignee, priority: draftPriority,
                                      size: Self.controlSize(scale: textScale),
                                      repeating: draftRepeats)
                } else if draftKind == .unassigned {
                    // Nobody's: the "U", as the row and web's add field draw it (ADEV-807).
                    MacUnassignedMark(priority: draftPriority,
                                      size: Self.controlSize(scale: textScale),
                                      repeating: draftRepeats)
                } else {
                    MacTaskCheckbox(completed: false, priority: draftPriority,
                                    size: Self.controlSize(scale: textScale),
                                    // The add-row previews what the task will be, repeat
                                    // included — the list's default repeat (ca13c94b).
                                    repeating: draftRepeats)
                }
            }
            // On the board the control keeps the cards' control column, so the field's text
            // starts where the card titles do (ADEV-490).
            .frame(width: Self.controlWidth(style))
            .contentShape(Rectangle())
            .onTapGesture { showDraftDefaults = true }
            .macPointingHand()
            .help(NSLocalizedString("tasks.priority", comment: ""))
            .popover(isPresented: $showDraftDefaults, arrowEdge: .top) {
                draftDefaultsPicker
                    .task(id: assigneeQuestion) { await AssigneePicks.ask(assigneeQuestion) }
                    .task(id: assigneeQuestion.listIds) { await assignableAgents.refresh(on: assigneeQuestion.listIds) }
            }

            // Wraps + expands vertically for long titles (a02a6819); Return still commits.
            TextField(NSLocalizedString("tasks.add_task_placeholder", comment: ""), text: $draftTitle, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .macFont(MacTypography.rowTitle)
                .macTextSelection()
                // Not a credential field — avoids the AutoFill panel rather than closing it (AITD-443).
                .textContentType(MacStrayAutoFillPanel.quickAddContentType)
                .focused($focused)
                .onSubmit { commitDraft() }
                // The caret was unreachable except by clicking the field: the FocusState was
                // bound here and set by nothing, which is "add task didn't always have a cursor
                // prompt" (b71850e6). WHEN it takes focus is MacAddTaskBar's rule; the caller
                // evaluates it and says so through `takesFocus`.
                // Focus on appear, exactly as b71850e6 set it up — the caret is not delayed and no
                // keystroke is lost. Focusing is what summons macOS's empty AutoFill popover, so
                // EVERY focus arms the watch that closes it (AITD-333) — not just the first one in
                // the process: a window reopened from the Dock or the menu bar focuses a new field
                // and gets the panel again (AITD-436). The watch owns its own state and ignores a
                // call while running: SwiftUI rebuilds this field during launch, and hanging the
                // timer off the view's lifecycle meant `onDisappear` killed it before it ticked.
                .onAppear { if takesFocus { takeFocus() } }
                .onChange(of: focusKey) { if takesFocus { takeFocus() } }
                .accessibilityLabel(NSLocalizedString("tasks.add_task_placeholder", comment: ""))
                .accessibilityIdentifier(style == .list ? "tasks.quickAdd" : "board.quickAdd")

            // The list's default DUE DATE, previewed (Task 3d47cb62). Priority, repeat and assignee
            // already show on the checkbox; the date was applied silently, so the first you knew of
            // it was the task appearing with a date you never typed. Absent when the list has none.
            if let due = MacQuickAddPreview.dueDateLabel(for: list, pick: draftDuePick) {
                HStack(spacing: 3) {
                    Image(systemName: "calendar")
                    Text(due)
                }
                .macFont(MacTypography.rowMeta)
                .foregroundStyle(Theme.textSecondary)
                .help(NSLocalizedString("lists.due_date", comment: ""))
                .accessibilityIdentifier("tasks.quickAdd.defaultDueDate")
            }

            // Right: one slot, as on iOS (ADEV-808): the mic while the field is empty, ⊕ once
            // there is something to add. ⊕ adds the task and, where the core's composer opens
            // one (a list, ADEV-962), opens its details, as iOS; Return just adds.
            switch VoiceAdd.trailingControl(
                text: draftTitle,
                micAvailable: VoiceAdd.showsMic(speechAvailable: VoiceAddRecorder.isSupported, enabled: voiceAddEnabled),
                listening: voiceRecorder.phase != .idle
            ) {
            case .mic:
                voiceButton
            case .submit:
                Button { commitDraft(openDetails: true) } label: {
                    Image(systemName: "plus.circle.fill")
                        .macFont(style == .list ? .title2 : .title3)
                        .foregroundStyle(MacQuickAdd.isCommittable(draftTitle) ? Theme.accent : Theme.textMuted)
                }
                .buttonStyle(.plain)
                .disabled(!MacQuickAdd.isCommittable(draftTitle))
                .macPointingHand()
                .help(NSLocalizedString("tasks.new_task", comment: ""))
            }
        }
        // ONE input card holding the checkbox, the field and ⊕ (iOS / web parity). The internal
        // padding matches MacTaskRow's card, so the quick-add checkbox sits in the same column as
        // the checkboxes of the rows above it.
        .padding(.horizontal, Self.horizontalPadding(style))
        .padding(.vertical, Self.verticalPadding(style))
        // The SAME surface a task row card uses (white on Light/Ocean) rather than the grey input
        // fill — the add row should read as a task card you are about to fill in, like iOS. Its
        // corners are the composer field's in a list and the board card's on a board (ADEV-955,
        // ADEV-1004).
        .background(MacSelectionStyle.fill(isSelected: false), in: RoundedRectangle(cornerRadius: Self.cornerRadius(style)))
        .overlay(RoundedRectangle(cornerRadius: Self.cornerRadius(style)).stroke(Theme.inputBorder, lineWidth: Self.borderWidth))

        let card = bar
            .onChange(of: voiceRecorder.transcript) { _, transcript in
                guard let base = dictationBase else { return }
                draftTitle = VoiceAdd.field(typed: base, transcript: transcript.text)
            }
            .onDisappear {
                dictationBase = nil
                _Concurrency.Task { _ = await voiceRecorder.stop() }
            }
            .alert(
                NSLocalizedString("voice_add.failed_title", comment: ""),
                isPresented: Binding(get: { voiceFailure != nil }, set: { if !$0 { voiceFailure = nil } })
            ) {
                Button(NSLocalizedString("actions.ok", comment: ""), role: .cancel) {}
            } message: {
                Text(voiceFailure == .microphoneDenied
                     ? NSLocalizedString("voice_add.microphone_denied", comment: "")
                     : NSLocalizedString("voice_add.unavailable", comment: ""))
            }

        switch style {
        case .list:
            card
                // The lift shadow falls AWAY from the rows: down when the card leads the list, up
                // when it trails.
                .shadow(color: .black.opacity(0.1), radius: 8, x: 0, y: placement == .top ? 2 : -2)
                .frame(maxWidth: .infinity)
                // Same outer margin as a row CARD: the rows sit inside an inset List, so matching
                // their 8pt card padding alone left the add row wider than the rows above it.
                .padding(.horizontal, MacLayout.rowTrailingGap)
                .padding(.vertical, 8)
                .macTextSelection()
        case .boardColumn:
            // The column is already the frame; the cards above it carry no lift either.
            card.frame(maxWidth: .infinity).macTextSelection()
        }
    }

    // MARK: - Voice add (ADEV-796)

    /// The mic: click to dictate into the field, click again to stop. The words are on-device
    /// speech; the person still adds the task with Return or ⊕, as on iOS.
    private var voiceButton: some View {
        Button(action: toggleDictation) {
            Group {
                switch voiceRecorder.phase {
                case .preparing:
                    ProgressView().controlSize(.small)
                case .listening:
                    Image(systemName: "stop.circle.fill").foregroundStyle(Theme.palette.priorityHigh)
                case .idle:
                    // Filled like the ⊕ it swaps with, so the slot keeps its shape (ADEV-808).
                    Image(systemName: "mic.circle.fill").foregroundStyle(Theme.accent)
                }
            }
            .macFont(style == .list ? .title2 : .title3)
        }
        .buttonStyle(.plain)
        .disabled(voiceRecorder.phase == .preparing)
        .macPointingHand()
        .help(voiceLabel)
        .accessibilityLabel(voiceLabel)
        .accessibilityIdentifier("quickAdd.voice")
    }

    private var voiceLabel: String {
        voiceRecorder.phase == .listening
            ? NSLocalizedString("voice_add.stop", comment: "")
            : NSLocalizedString("voice_add.start", comment: "")
    }

    private func toggleDictation() {
        if voiceRecorder.phase == .listening {
            guard let base = dictationBase else { return }
            dictationBase = nil
            _Concurrency.Task {
                let spoken = await voiceRecorder.stop()
                draftTitle = VoiceAdd.field(typed: base, transcript: spoken)
                focused = true
            }
            return
        }
        dictationBase = draftTitle
        _Concurrency.Task {
            do {
                try await voiceRecorder.start()
            } catch {
                dictationBase = nil
                voiceFailure = error as? VoiceAddRecorder.Failure ?? .unavailable
            }
        }
    }

    // The list's bar is the composer's field at the compact density: its numbers are the core's
    // compact composer tokens (DS45, ADEV-1004), as iOS's field reads the comfortable ones (DS44).
    // They are the compact row's insets and corners, so the checkbox keeps the rows' column.
    private typealias Composer = AstridTokens.Layout.Compact

    /// The card's inner leading/trailing inset — where the checkbox starts.
    static func horizontalPadding(_ style: Style) -> CGFloat {
        style == .list ? Composer.composerFieldPaddingX : BoardColumnGeometry.Compact.cardPadding
    }

    /// The card's inset above and below the field: the composer field's in the list, the board's
    /// own tighter trim in a column.
    static func verticalPadding(_ style: Style) -> CGFloat {
        style == .list ? Composer.composerFieldPaddingY : 6
    }

    /// The card's corners: the composer field's in the list, a board card's on the board
    /// (ADEV-955). It was 10 and 6, and the 10 matched nothing the rows above it drew.
    static func cornerRadius(_ style: Style) -> CGFloat {
        style == .list ? Composer.composerFieldRadius : AstridTokens.Layout.Compact.boardCardRadius
    }

    /// The card's `input-border` stroke: the composer field's hairline (ADEV-1004).
    static let borderWidth = Composer.composerFieldBorderWidth

    /// The leading control's side: a row's checkbox, times the composer's assignee scale, so a
    /// face fills the square the checkbox would (ADEV-1004).
    static func controlSize(scale: CGFloat) -> CGFloat {
        MacTaskVisuals.rowCheckboxSize(scale: scale) * Composer.composerAssigneeScale
    }

    /// The leading control's column width: the board cards' on the board (ADEV-490), the
    /// control's own in the list.
    static func controlWidth(_ style: Style) -> CGFloat? {
        style == .boardColumn ? BoardColumnGeometry.Compact.control : nil
    }

    /// Put the caret here, and watch for the AutoFill panel that focusing summons.
    private func takeFocus() {
        focused = true
        MacStrayAutoFillPanel.beginWatch()
    }

    // MARK: - Draft defaults

    /// The assignee id the next task will get — the override (`"unassigned"` for nobody), else
    /// the list's default.
    private var draftAssigneeId: String? {
        draftAssigneeOverride
            ?? ListQuickAddDefaults.resolve(list, currentUserId: auth.userId).assigneeId
    }

    /// Which mark the add row wears — the task row's three states, from the shared rule
    /// (ADEV-807): the checkbox when it is mine, the "U" when it is nobody's, a photo otherwise.
    private var draftKind: TaskLeadingControl {
        TaskLeadingControl.draftKind(assigneeId: draftAssigneeId, currentUserId: auth.userId)
    }

    /// The person whose photo the add row shows, when the task is headed to someone ELSE.
    private var draftAssignee: User? {
        guard case .avatar(let id) = draftKind else { return nil }
        // Only show an avatar for someone we can actually name: a synthesised User with no name
        // rendered as "??", which is not a person (task follow-up). The list's owner is a person
        // we can name too, whether or not the members feed has loaded them (as iOS's quick add).
        if let member = listMembers.first(where: { $0.userId == id })?.user { return member }
        return list?.owner?.id == id ? list?.owner : nil
    }

    /// What "list default" resolves to for the Who row, so the picker states the real outcome
    /// rather than an abstract label.
    private var listDefaultAssigneeLabel: String {
        // The shared rule (AITD-387), so the add bar and the ⌥Space window cannot describe the
        // same default with two different words.
        MacDraftDefaults.defaultAssigneeLabel(defaultAssigneeId: list?.defaultAssigneeId,
                                              currentUserId: auth.userId,
                                              members: listMemberChoices)
    }

    /// Members of the list, for the assignee picker.
    private var listMembers: [ListMember] {
        list.flatMap { memberService.membersByList[$0.id] } ?? []
    }

    /// Override the defaults for the NEXT task only — the same idea as iOS's quick-add picker.
    ///
    /// The picker itself is `MacDraftDefaultsPicker` (AITD-387) so the global ⌥Space window can
    /// offer the same options instead of a second copy of them. What stays here is the part that
    /// is genuinely about THIS bar: the choices come from its list's members.
    @ViewBuilder private var draftDefaultsPicker: some View {
        MacDraftDefaultsPicker(
            priorityOverride: $draftPriorityOverride,
            assigneeOverride: $draftAssigneeOverride,
            resolvedPriority: draftPriority,
            defaultAssigneeLabel: listDefaultAssigneeLabel,
            assigneeChoices: MacDraftDefaults.assigneeChoices(
                members: listMemberChoices, currentUserId: auth.userId, hasList: true),
            offersPriority: TaskCapabilities.allows(.priority, listIds: list.map { [$0.id] } ?? [],
                                                    lists: ListService.shared.lists),
            listChoices: offeredLists, chosenListId: list?.id, onChooseList: onChooseList,
            duePick: composer?.offers(.due) == true ? $draftDuePick : nil,
            defaultDue: MacQuickAddPreview.defaultDue(for: list))
    }

    /// Where this bar is, for the core's composer model (ADEV-957).
    private var surface: ComposerRule.Surface {
        MacAddTaskBar.surface(inColumn: column != nil, hasListChoices: !listChoices.isEmpty)
    }

    /// The core's composer for this bar: on its list, or on the project's lists.
    private var composer: ComposerRule.Composer? {
        try? ComposerRule.ask(surface: surface, list: listChoices.isEmpty ? list : nil,
                              lists: listChoices, currentUserId: auth.userId, widthClass: .wide)
    }

    /// The List row's lists: the project's lists narrowed by the core's composer model to the ones
    /// this person may add to, in its order; empty when it draws no List row (ADEV-957).
    private var offeredLists: [TaskList] {
        guard !listChoices.isEmpty, let composer else { return [] }
        return composer.listChoices(in: listChoices)
    }

    /// What the Who row asks the core: the destination list, the agents on offer and who is
    /// signed in — the question the task details' picker asks.
    private var assigneeQuestion: AssigneeQuestion {
        let listIds = list.map { [$0.id] } ?? []
        return AssigneeQuestion(listIds: listIds, agents: assignableAgents.offered(on: listIds),
                                currentUser: auth.currentUser)
    }

    /// Who the task can go to, in the core's order (CONTRACTS D47); the list's members only for the
    /// moment before the core has answered.
    private var listMemberChoices: [MacAssigneeChoice] {
        MacAssigneeOptions.choices(AssigneePicks.answer(assigneeQuestion), members: listMembers)
    }

    /// Whether a task added right now would repeat — i.e. the list carries a default repeat.
    /// The checkbox previews it, the same way it previews the default priority.
    private var draftRepeats: Bool {
        ListQuickAddDefaults.resolve(list, currentUserId: nil).repeating != nil
    }

    /// The priority the checkbox displays: the user's override if they picked one, otherwise the
    /// destination list's default.
    private var draftPriority: Task.Priority {
        let raw = ListQuickAddDefaults.resolve(list, currentUserId: nil,
                                               priority: draftPriorityOverride).priority
        return Task.Priority(rawValue: raw) ?? .none
    }

    // MARK: - Commit

    /// Commit the draft. Empty text creates nothing (no junk tasks).
    /// - Parameter openDetails: ⊕ opens the new task's details (iOS / web); Return does not.
    private func commitDraft(openDetails: Bool = false) {
        let lists = ListService.shared.lists
        guard var args = MacQuickAdd.makeArgs(rawText: draftTitle, selectedListId: selectedListId,
                                              lists: lists,
                                              smartEnabled: UserSettingsService.shared.smartTaskCreationEnabled,
                                              selectionIsVirtual: selectionIsVirtual,
                                              priorityOverride: draftPriorityOverride,
                                              currentUserId: auth.userId,
                                              duePick: draftDuePick) else { return }
        // A board column: born in the column it was typed into, role and all (AITD-328). It used
        // to be created bare and then moved, and the move dropped the role — so a card typed into
        // Doing resolved to Inbox and appeared there.
        var statusRole: String?
        var complete = false
        if let column, let domainListId = selectedListId {
            let card = MacBoardAdd.newCard(in: column, domainListId: domainListId)
            args = MacBoardAdd.placing(args, in: card)
            statusRole = card.statusRole
            complete = card.complete
        }
        draftTitle = ""
        // Adding while still dictating ends the dictation; its last words must not refill the field.
        if dictationBase != nil {
            dictationBase = nil
            _Concurrency.Task { _ = await voiceRecorder.stop() }
        }
        if MacAddTaskBar.retainsFocusAfterCommit { focused = true }
        let assigneeOverride = draftAssigneeOverride
        draftPriorityOverride = nil          // the overrides apply to one task, like iOS
        draftAssigneeOverride = nil
        draftDuePick = .listDefault
        let assigneeId = assigneeOverride == "unassigned" ? nil : (assigneeOverride ?? args.assigneeId)
        let onOpen = onOpen
        // ⊕ opens the new task where the core's composer says a create opens it, as iOS's plus
        // does (ADEV-962): a list, not a board column or a project. Return only adds.
        let opensAfter = openDetails && MacAddTaskBar.plusOpensTask(composer, on: surface)
        AppActions.perform(column == nil ? "Add task" : "Add card") {
            // Typed into the Waiting column, the core asks what it waits for (AITD-631): the
            // prompt creates it with the answer, and Cancel creates nothing.
            try await WaitingPromptPresenter.shared.move(Task(id: WaitCondition.draftTaskId, title: args.title, assigneeId: assigneeId)) { wait in
                let created = try await TaskService.shared.createTask(
                    listIds: args.listIds, title: args.title, priority: args.priority,
                    whenDate: args.whenDate, whenTime: args.whenTime,
                    assigneeId: assigneeId,
                    isPrivate: args.isPrivate,
                    repeating: args.repeating, repeatingData: args.repeatingData,
                    statusRole: statusRole, wait: wait)
                // Done goes through completeTask, never updateTask(completed:) — the only path that
                // rolls a repeating task forward (ASTRID.md §0 rule 2).
                if complete {
                    _ = try await TaskService.shared.completeTask(id: created.id, completed: true, task: created)
                }
                if opensAfter { onOpen?(created) }
            }
        }
    }
}
#endif
