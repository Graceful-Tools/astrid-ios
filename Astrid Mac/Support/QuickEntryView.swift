//  QuickEntryView.swift
//  Astrid for Mac — global quick-entry (M0 de-risk target / M2)
//
//  Minimal capture window opened by the global hotkey. For the M0 spike it just needs to
//  appear from anywhere and dismiss. In M2 the text is parsed for natural-language dates and
//  #list / !task tokens (reuse the existing parser) and saved through TaskService → Outbox.

#if os(macOS)
import AstridCore
import SwiftUI
import AppKit
import Combine

/// Owns the GlobalHotKey and opens the "Quick Add" window when it fires.
final class QuickEntryHotKeyController: ObservableObject {
    static let windowID = "quick-add"
    private var hotKey: GlobalHotKey?
    /// How the key is made — Carbon in the app, a fake registrar in tests (AITD-540).
    private let makeHotKey: (@escaping () -> Void) -> GlobalHotKey?

    init(makeHotKey: @escaping (@escaping () -> Void) -> GlobalHotKey? = { GlobalHotKey(action: $0) }) {
        self.makeHotKey = makeHotKey
    }

    /// Whether ⌥Space is registered. Read by tests; the app only ever asks to register.
    var isRegistered: Bool { hotKey != nil }

    @MainActor func registerIfNeeded() {
        guard hotKey == nil else { return }
        // Default ⌥Space; make user-rebindable in M2.
        hotKey = makeHotKey { [weak self] in self?.open() }
        if hotKey == nil {
            NSLog("[Astrid][M0] GlobalHotKey registration FAILED — see docs/archive/MAC_M0_NOTES.md fallback.")
        }
    }

    @MainActor private func open() {
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI Window is addressed by id; openWindow is injected where a View is available.
        // For M0 the AstridMacApp Window(id:) + this activate() is enough to prove the flow.
        NotificationCenter.default.post(name: .astridOpenQuickAdd, object: nil)
    }
}

extension Notification.Name {
    static let astridOpenQuickAdd = Notification.Name("astridOpenQuickAdd")
}

struct QuickEntryView: View {
    @State private var text = ""
    /// The same one-task overrides the add bar keeps (AITD-387). nil means "use the default".
    @State private var priorityOverride: Int?
    @State private var assigneeOverride: String?      // "unassigned" = explicitly no one
    /// The list picked in the List row (ADEV-962); nil is My Tasks, the window's default.
    @State private var chosenListId: String?
    /// The Due row's pick (ADEV-962), over the picked list's default date.
    @State private var duePick: ListQuickAddDefaults.DuePick = .listDefault
    @State private var showingOptions = false
    /// The agents every picker offers; the options popover asks for them as it opens (ADEV-1123).
    @ObservedObject private var assignableAgents = AssignableAgents.shared
    @ObservedObject private var listService = ListService.shared
    @ObservedObject private var auth = AuthManager.shared
    @ObservedObject private var memberService = ListMemberService.shared
    @ObservedObject private var assigneePicks = AssigneePicks.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macTextScale) private var textScale   // the box grows with the text (ADEV-406)

    /// The core's composer for the global entry (ADEV-962, core ADEV-943): every list this person
    /// may add to is on offer in the List row, and a create opens the new task.
    private var composer: ComposerRule.Composer? {
        try? ComposerRule.globalEntry(lists: listService.lists, currentUserId: auth.userId)
    }

    /// The List row's lists, in the core's order; empty when it draws no List row.
    private var offeredLists: [TaskList] { composer?.listChoices(in: listService.lists) ?? [] }

    /// The picked list, while it is still on offer. nil is My Tasks, which has no list defaults.
    private var chosenList: TaskList? {
        chosenListId.flatMap { id in offeredLists.first { $0.id == id } }
    }

    /// The priority this task would get right now: the override, else the picked list's default
    /// (My Tasks has none, AITD-387).
    private var resolvedPriority: Task.Priority {
        let raw = ListQuickAddDefaults.resolve(chosenList, currentUserId: nil,
                                               priority: priorityOverride).priority
        return Task.Priority(rawValue: raw) ?? .none
    }

    /// The mark the task will wear (ADEV-807): the override, else the picked list's default
    /// assignee (you, with no list).
    private var draftKind: TaskLeadingControl {
        let me = auth.userId
        let assignee = assigneeOverride
            ?? ListQuickAddDefaults.resolve(chosenList, currentUserId: me).assigneeId
        return TaskLeadingControl.draftKind(assigneeId: assignee, currentUserId: me)
    }

    /// What the Who row asks the core: the picked list (read again when the pick changes, as the
    /// composer's `followsPickedList` says), the agents on offer and who is signed in.
    private var assigneeQuestion: AssigneeQuestion {
        let listIds = chosenList.map { [$0.id] } ?? []
        return AssigneeQuestion(listIds: listIds, agents: assignableAgents.offered(on: listIds),
                                currentUser: auth.currentUser)
    }

    /// Who the task can go to: the picked list's people in the core's order; with no list, you.
    private var assigneeChoices: [MacAssigneeChoice] {
        guard let chosenList else {
            return MacDraftDefaults.assigneeChoices(members: [], currentUserId: auth.userId, hasList: false)
        }
        return MacAssigneeOptions.choices(AssigneePicks.answer(assigneeQuestion),
                                          members: memberService.membersByList[chosenList.id] ?? [])
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                // The same checkbox-as-options-button the add bar uses: it previews what the task
                // will start as, and opens the picker (AITD-387). Picked "Unassigned", it is the
                // "U" the task will wear, not the checkbox that says "yours" (ADEV-807).
                Group {
                    if draftKind == .unassigned {
                        // The composer's leading control, the add bar's (ADEV-1004).
                        MacUnassignedMark(priority: resolvedPriority,
                                          size: MacQuickAddBar.controlSize(scale: textScale))
                    } else {
                        MacTaskCheckbox(completed: false, priority: resolvedPriority,
                                        size: MacQuickAddBar.controlSize(scale: textScale),
                                        repeating: false)
                    }
                }
                    .contentShape(Rectangle())
                    .onTapGesture { showingOptions = true }
                    .macPointingHand()
                    .help(NSLocalizedString("tasks.priority", comment: ""))
                    .popover(isPresented: $showingOptions, arrowEdge: .top) {
                        MacDraftDefaultsPicker(
                            priorityOverride: $priorityOverride,
                            assigneeOverride: $assigneeOverride,
                            resolvedPriority: resolvedPriority,
                            // With no list the default really is you — say so rather than naming
                            // a list default that does not exist here.
                            defaultAssigneeLabel: MacDraftDefaults.defaultAssigneeLabel(
                                defaultAssigneeId: chosenList?.defaultAssigneeId,
                                currentUserId: auth.userId,
                                members: assigneeChoices),
                            assigneeChoices: assigneeChoices,
                            offersPriority: TaskCapabilities.allows(
                                .priority, listIds: chosenList.map { [$0.id] } ?? [],
                                lists: listService.lists),
                            // The List row the core's global-entry composer offers (ADEV-962),
                            // led by My Tasks, the window's default destination (AITD-387).
                            listChoices: offeredLists,
                            chosenListId: chosenList?.id,
                            onChooseList: { id in
                                chosenListId = id.isEmpty ? nil : id
                                // Who is read again for the list picked.
                                assigneeOverride = nil
                            },
                            noListLabel: NSLocalizedString("navigation.my_tasks", comment: ""),
                            duePick: composer?.offers(.due) == true ? $duePick : nil,
                            defaultDue: MacQuickAddPreview.defaultDue(for: chosenList))
                        .task(id: assigneeQuestion) { await AssigneePicks.ask(assigneeQuestion) }
                        .task(id: assigneeQuestion.listIds) { await assignableAgents.refresh(on: assigneeQuestion.listIds) }
                    }

                TextField(NSLocalizedString("mac.quick_add_placeholder", comment: ""), text: $text, axis: .vertical)
                    .lineLimit(1...4)   // wraps + expands vertically (a02a6819)
                    .textFieldStyle(.plain)
                    .macFont(.title2)
                    .macTextSelection()
                    .onSubmit(save)
            }
            HStack {
                Spacer()
                Button(NSLocalizedString("actions.cancel", comment: "")) { dismiss() }.keyboardShortcut(.escape, modifiers: [])
                Button(NSLocalizedString("actions.add", comment: ""), action: save).keyboardShortcut(.return, modifiers: [])
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || composer?.canAdd == false)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Theme.bgPrimary)
        .macTextSelection()
    }

    private func save() {
        // The core's gate (ADEV-962): nobody signed in may not add.
        if composer?.canAdd == false { return }
        // Use the shared SmartTaskParser (dates/priority/#lists/repeat) — same engine as the sidebar
        // and menu-bar quick-add — instead of the naive local QuickEntryParser (Task fa267754).
        guard let args = MacQuickAdd.makeGlobalArgs(rawText: text, lists: listService.lists,
                                                    smartEnabled: UserSettingsService.shared.smartTaskCreationEnabled,
                                                    priorityOverride: priorityOverride,
                                                    currentUserId: auth.userId,
                                                    chosenListId: chosenList?.id,
                                                    duePick: duePick) else {
            NSLog("[Astrid] QuickEntry: nothing to add (empty text)")
            return
        }
        // The assignee override is applied HERE rather than inside makeGlobalArgs, exactly as the
        // add bar does it — "unassigned" is a deliberate nobody, not a missing value (AITD-387).
        let chosenAssignee = assigneeOverride
        // The global entry opens the task it made (the core's composer, ADEV-962).
        let opensNewTask = composer?.opensNewTask ?? true
        // Offline-first: creates locally + journals through the Outbox, syncs when online.
        AppActions.perform("Add task") {
            let created = try await TaskService.shared.createTask(
                listIds: args.listIds, title: args.title, priority: args.priority,
                whenDate: args.whenDate, whenTime: args.whenTime,
                assigneeId: chosenAssignee == "unassigned" ? nil : (chosenAssignee ?? args.assigneeId),
                isPrivate: args.isPrivate,
                repeating: args.repeating, repeatingData: args.repeatingData)
            if opensNewTask {
                await MainActor.run {
                    MacReopen.showMainWindow()
                    MacAppModel.shared.openTask(listId: MacQuickAdd.openingListId(for: created),
                                                taskId: created.id)
                }
            }
        }
        text = ""
        // The overrides apply to ONE task, like iOS and like the add bar — the list pick too, so
        // the next capture starts in My Tasks again, never in a list nobody chose this time
        // (AITD-387).
        priorityOverride = nil
        assigneeOverride = nil
        chosenListId = nil
        duePick = .listDefault
        dismiss()
    }
}
#endif
