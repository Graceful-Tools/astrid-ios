import SwiftUI

/// New TaskDetailView with inline editing (matching mobile web app)
struct TaskDetailViewNew: View {
    @Environment(\.colorScheme) var colorScheme
    @ThemedPalette private var palette
    @Environment(\.dismiss) var dismiss
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean

    // Effective theme - Auto resolves to Light or Dark based on system setting
    private var effectiveTheme: ThemeMode {
        themeMode.resolved(for: colorScheme)
    }

    @State private var task: Task
    let isReadOnly: Bool  // View-only mode for public lists
    var onClose: (() -> Void)?  // iPad panel close callback (clears selectedTask)
    // Expand/collapse the iPad panel (task c5ba07ed). nil where there is nothing to expand
    // INTO — pushed full-screen on iPhone, and in a sheet — so the control simply isn't drawn.
    var isFullScreen: Bool = false
    var onToggleFullScreen: (() -> Void)?
    /// Opened inline on a board card: back is an up chevron that folds the card (AITD-661).
    var collapsesInPlace: Bool = false
    @StateObject private var taskService = TaskService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var notificationPromptManager = NotificationPromptManager.shared

    // Editable state
    @State private var editedTitle: String
    @State private var editedDescription: String
    @State private var editedDueDate: Date?
    @State private var editedDueTime: Date?
    @State private var editedRepeating: Task.Repeating?
    @State private var editedRepeatingData: CustomRepeatingPattern?
    @State private var editedRepeatFrom: Task.RepeatFromMode?
    @State private var editedPriority: Task.Priority
    @State private var editedListIds: [String]
    @State private var editedAssigneeId: String?
    @State private var isCompleted: Bool
    @State private var showingCompleteSubtasksPrompt = false
    @State private var isAllDay: Bool  // Track all-day state independently
    @State private var showTimer: Bool = false // New state for timer
    // Comment bar visibility: the bar lives in a bottom safeAreaInset, so it
    // rides up with the keyboard. When the keyboard belongs to ANOTHER input
    // (subtask field, description editor), the bar collapses (not unmounted —
    // that would drop the draft and, mid-race, dismiss its own keyboard).
    @State private var keyboardVisible = false
    @State private var commentInputFocused = false
    @State private var hideCommentBar = false

    /// Decide (slightly debounced) whether the comment bar should collapse:
    /// keyboard up + focus not on the comment input = some other editor owns
    /// it. The delay outlasts the keyboardWillShow ↔ focus-report race.
    private func reevaluateCommentBar(after delay: Double = AstridTokens.Timing.commentBarSettleMs / 1000) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            withAnimation(.easeOut(duration: AstridTokens.Motion.mediumDuration)) {
                hideCommentBar = keyboardVisible && !commentInputFocused
            }
        }
    }
    /// One editor at a time, one save rule — the same coordinator the Mac detail uses
    /// (55010e29). iOS already saved the title on blur; what it lacked was exclusivity, so
    /// the title and the comment box could both be live at once.
    @StateObject private var editing = EditingSession()
    private static let titleEditor: EditorID = "ios.detail.title"

    @FocusState private var isTitleFocused: Bool  // Focus state for title field

    // Action menu state (moved from TaskActionsView)
    @State private var showingCopySheet = false
    @State private var showingShareSheet = false
    @State private var showingDeleteConfirmation = false

    @State private var showingDecisionComposer = false // ADEV-189

    // Scroll actions (set by ScrollViewReader)
    @State private var scrollToTopAction: (() -> Void)?
    @State private var scrollToBottomAction: (() -> Void)?

    init(task: Task, isReadOnly: Bool = false, onClose: (() -> Void)? = nil,
         isFullScreen: Bool = false, onToggleFullScreen: (() -> Void)? = nil,
         collapsesInPlace: Bool = false) {
        self._task = State(initialValue: task)
        self.collapsesInPlace = collapsesInPlace
        self.isReadOnly = isReadOnly
        self.onClose = onClose
        self.isFullScreen = isFullScreen
        self.onToggleFullScreen = onToggleFullScreen
        _editedTitle = State(initialValue: task.title)
        _editedDescription = State(initialValue: task.description)
        _editedDueDate = State(initialValue: task.dueDateTime)
        _editedDueTime = State(initialValue: task.isAllDay ? nil : task.dueDateTime)
        _editedRepeating = State(initialValue: task.repeating)
        _editedRepeatingData = State(initialValue: task.repeatingData)
        _editedRepeatFrom = State(initialValue: task.repeatFrom ?? .COMPLETION_DATE)
        _editedPriority = State(initialValue: task.priority)

        // 🔧 FIX: Compute listIds from lists array if not provided by API
        // This supports both old API (lists only) and new API (lists + listIds)
        let computedListIds: [String]
        if let listIds = task.listIds, !listIds.isEmpty {
            computedListIds = listIds
        } else if let lists = task.lists {
            computedListIds = lists.map { $0.id }
        } else {
            computedListIds = []
        }
        _editedListIds = State(initialValue: computedListIds)

        _editedAssigneeId = State(initialValue: task.assigneeId)
        _isCompleted = State(initialValue: task.completed)
        _isAllDay = State(initialValue: task.isAllDay)
    }

    // Check if task belongs to any PUBLIC list
    private var isPublicListTask: Bool {
        task.lists?.contains(where: { $0.privacy == .PUBLIC }) ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            // A custom bar rather than a toolbar because iOS 26 draws toolbar items as
            // glass bubbles. It lives in `TaskDetailHeaderBar` (AITD-425) — this was the
            // largest file in the repo and the header was the most separable thing in it.
            TaskDetailHeaderBar(
                isReadOnly: isReadOnly, task: task,
                onClose: onClose, onTaskChanged: { task = $0; isCompleted = $0.completed },
                isFullScreen: isFullScreen,
                onToggleFullScreen: onToggleFullScreen,
                collapsesInPlace: collapsesInPlace,
                scrollToTopAction: scrollToTopAction,
                background: toolbarBackgroundColor,
                showingCopySheet: $showingCopySheet,
                showingShareSheet: $showingShareSheet,
                showingDeleteConfirmation: $showingDeleteConfirmation
            )

            mainContent
        }
        .background(getBackgroundColor())  // Ensures consistent bg in dark mode on iPad panels
        .navigationBarBackButtonHidden(true)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .enableInteractivePopGesture()
            .sheet(isPresented: $showingCopySheet) {
                CopyTaskView(task: task, currentListId: task.listIds?.first ?? task.lists?.first?.id)
            }
            .sheet(isPresented: $showingShareSheet) {
                ShareTargetView(task: task)
            }
            .confirmationDialog(
                NSLocalizedString(TaskCapabilities.deleteWording(listIds: editedListIds, lists: listService.lists).confirmKey, comment: ""),
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button(NSLocalizedString(TaskCapabilities.deleteWording(listIds: editedListIds, lists: listService.lists).buttonKey, comment: ""), role: .destructive) {
                    _Concurrency.Task {
                        try? await TaskService.shared.deleteTask(id: task.id, task: task)
                        // The panel / inline board card closes itself; only a presented detail
                        // dismisses. An inline card has nothing presented, so `dismiss()` there
                        // would pop the screen the board sits in (AITD-628).
                        if let onClose { onClose() } else { dismiss() }
                    }
                }
                Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { }
            }
            .task {
                await refreshTaskDetails()
            }
            .onDisappear {
                // Save any unsaved title/description changes when navigating away
                if !isReadOnly {
                    saveTitle()
                    saveDescription()
                }
            }
            .fullScreenCover(isPresented: $showTimer) {
                TaskTimerView(task: $task, onUpdate: { updatedTask in
                    self.task = updatedTask
                    // Sync local state with updated task
                    self.editedTitle = updatedTask.title
                    self.editedDescription = updatedTask.description
                    self.editedDueDate = updatedTask.dueDateTime
                    self.editedPriority = updatedTask.priority
                    self.isCompleted = updatedTask.completed
                })
            }
            .alert(NSLocalizedString("notifications.enable_push", comment: ""), isPresented: $notificationPromptManager.showPromptAlert) {
                Button(NSLocalizedString("notifications.not_now", comment: ""), role: .cancel) { }
                Button(NSLocalizedString("notifications.enable", comment: "")) {
                    _Concurrency.Task {
                        _ = await notificationPromptManager.requestNotificationPermission()
                    }
                }
            } message: {
                Text(NSLocalizedString("notifications.enable_message", comment: ""))
            }
            .alert(NSLocalizedString("notifications.disabled", comment: ""), isPresented: $notificationPromptManager.showSettingsPrompt) {
                Button(NSLocalizedString("notifications.not_now", comment: ""), role: .cancel) { }
                Button(NSLocalizedString("notifications.open_settings", comment: "")) {
                    notificationPromptManager.openSettings()
                }
            } message: {
                Text(NSLocalizedString("notifications.disabled_message", comment: ""))
            }
    }

    // MARK: - View Components

    private var mainContent: some View {
        ScrollViewReader { proxy in
            ScrollView {

                VStack(spacing: Theme.spacing12) {
                    // Anchor for scroll-to-top
                    Color.clear
                        .frame(height: 0)
                        .id("top")

                    // 1. Title and Completion Checkbox
                    HStack(alignment: .center, spacing: Theme.spacing12) {
                    // The SAME leading control the task row shows — checkbox, or the assignee's
                    // photo in a priority-coloured square when it belongs to someone else — and
                    // it now holds priority, assignee and Complete behind it (42013da7).
                    if !isReadOnly {
                        TaskDetailLeadingControl(
                            task: task,
                            isCompleted: isCompleted,
                            priority: $editedPriority,
                            assigneeId: $editedAssigneeId,
                            listIds: editedListIds,
                            repeating: editedRepeating,
                            onWillPresent: {
                                // The popover would otherwise open above the keyboard and be
                                // squeezed into whatever is left (42013da7). Focus is the
                                // parent's, so dismissing it stays here.
                                isTitleFocused = false
                                UIApplication.shared.sendAction(
                                    #selector(UIResponder.resignFirstResponder),
                                    to: nil, from: nil, for: nil)
                            },
                            onSaveAssignee: { await saveAssignee($0) },
                            onToggleCompletion: { toggleCompletion() },
                            onTaskUpdated: { self.task = $0 }
                        )
                        .confirmationDialog(
                            NSLocalizedString("task_detail.complete_subtasks_title", comment: "Complete sub-tasks?"),
                            isPresented: $showingCompleteSubtasksPrompt,
                            titleVisibility: .visible
                        ) {
                            Button(NSLocalizedString("task_detail.complete_all_subtasks", comment: "Mark all sub-tasks complete")) {
                                performCompletion(alsoCompleteSubtasks: true)
                            }
                            Button(NSLocalizedString("task_detail.complete_only_this", comment: "Only this task")) {
                                performCompletion(alsoCompleteSubtasks: false)
                            }
                            Button(NSLocalizedString("actions.cancel", comment: "Cancel"), role: .cancel) {}
                        }
                    }

                    // Title display
                    if isReadOnly {
                        Text(editedTitle)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.spacing12)
                            .background(palette.bgSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    } else {
                        titleTextField
                    }
                }
                .padding(.horizontal, Theme.spacing16)
                .padding(.top, Theme.spacing8)
                .onChange(of: editing.activeEditor) { _, active in
                    // Exclusivity applied: whoever lost the session resigns, and resigning saves.
                    if active != Self.titleEditor { isTitleFocused = false }
                }
                .onDisappear { editing.commitAll() }
                .onChange(of: isTitleFocused) {
                    if isTitleFocused {
                        editing.begin(Self.titleEditor)
                    } else {
                        editing.end(Self.titleEditor)
                        if !isReadOnly { saveTitle() }
                    }
                }

                Divider()
                    .background(palette.border)

                // 1a. WHO (task 729a190e).
                //
                // Who first, then Date, then Priority, then Lists — the order stated once in
                // `TaskDetailFieldOrder.listMode` and shared with the Mac and web, because the
                // ask was continuity across them (task c8a1ff51). Priority used to be first
                // here; it now sits below the When row.
                if !isReadOnly {
                    TwoColumnRow(label: NSLocalizedString("tasks.assignee", comment: ""),
                                 icon: TaskFieldMark.who.symbolName) {
                        InlineAssigneePicker(
                            label: NSLocalizedString("tasks.assignee", comment: ""),
                            assigneeId: $editedAssigneeId,
                            taskListIds: editedListIds,
                            taskId: task.id,
                            availableLists: listService.lists,
                            onSave: { newAssigneeId in await saveAssignee(newAssigneeId) },
                            showLabel: false
                        )
                    }
                }

                // 2. Creator, for a public list task only.
                if isPublicListTask, let creator = task.creator {
                    TwoColumnRow(label: NSLocalizedString("tasks.created_by", comment: ""),
                                 icon: "person.crop.circle") {
                        NavigationLink(destination: UserProfileView(userId: creator.id)) {
                            HStack(spacing: Theme.spacing8) {
                                CachedAsyncImage(url: creator.image.flatMap { URL(string: $0) }) { image in
                                    image.resizable().aspectRatio(contentMode: .fill)
                                } placeholder: {
                                    ZStack {
                                        Circle().fill(Theme.accent)
                                        Text(creator.initials)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(Theme.accentText)
                                    }
                                }
                                .frame(width: 28, height: 28)
                                .clipShape(Circle())

                                Text(creator.displayName)
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // 3. When — Date, Time and Repeat on ONE row (Task 42013da7). Five stacked field
                // rows were what pushed the description below the fold; this is where the room
                // for it comes from. Time and Repeat stay conditional on a date, so with no date
                // the row is a single "Add date" chip rather than three empty controls.
                if (editedDueDate != nil || !isReadOnly) && TaskCapabilities.allows(.dueDate, listIds: editedListIds, lists: listService.lists) {
                    TwoColumnRow(label: NSLocalizedString("tasks.when", comment: ""), icon: "calendar") {
                        if isReadOnly {
                            HStack(spacing: Theme.spacing8) {
                                if let date = editedDueDate {
                                    Text(formatDateReadOnly(date))
                                        .font(Theme.Typography.body())
                                        .foregroundColor(palette.textPrimary)
                                }
                                if let time = editedDueTime {
                                    Text(time, style: .time)
                                        .font(Theme.Typography.body())
                                        .foregroundColor(palette.textPrimary)
                                }
                                if let repeating = editedRepeating, repeating != .never {
                                    Label(repeating.rawValue.capitalized, systemImage: "repeat")
                                        .font(Theme.Typography.caption1())
                                        .foregroundColor(palette.textSecondary)
                                }
                            }
                        } else {
                            // WRAPS when it has to, and only then. One HStack demanded the
                            // sum of three fixed-size chips — more than a phone row has —
                            // so the last was pushed off, and once the date grew a weekday
                            // it was the TIME that vanished. FlowLayout keeps them on one
                            // line while they fit and wraps when they do not.
                            FlowLayout(spacing: Theme.spacing8, rowSpacing: Theme.spacing8) {
                                ForEach(Array(TaskWhenRowLayout.controls(
                                    hasDate: editedDueDate != nil
                                ).enumerated()), id: \.offset) { _, control in
                                    whenControl(control)
                                }
                            }
                        }
                    }

                }

                // 6. PRIORITY — after the Date row, before Lists
                // (task c8a1ff51). Marked with "!!!" rather than a flag: the marks are the
                // vocabulary the app already uses for priority in rows, quick add and the
                // board, so the row is recognisable without reading its label, and the flag
                // only ever said "some field about importance".
                if !isReadOnly && TaskCapabilities.allows(.priority, listIds: editedListIds, lists: listService.lists) {
                    TwoColumnRow(label: NSLocalizedString("tasks.priority", comment: ""),
                                 glyph: TaskFieldMark.priority.glyphText) {
                        // The SAME picker the popover uses, so the two layouts cannot drift
                        // into offering different priorities for the same field.
                        PriorityButtonPicker(priority: $editedPriority, onSave: { newPriority in
                            _ = try await taskService.updateTask(taskId: task.id,
                                                                 priority: newPriority.rawValue,
                                                                 task: task)
                        })
                    }
                }

                // 7. Lists
                TwoColumnRow(label: NSLocalizedString("navigation.lists", comment: "Lists"),
                             icon: TaskFieldMark.lists.symbolName) {
                    if isReadOnly {
                        if let lists = task.lists, !lists.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.spacing4) {
                                ForEach(lists) { list in
                                    HStack(spacing: Theme.spacing8) {
                                        ListImageView(list: list, size: 8)
                                        Text(list.name)
                                            .font(Theme.Typography.caption1())
                                            .foregroundColor(palette.textPrimary)
                                    }
                                }
                            }
                        }
                    } else {
                        InlineListsPicker(
                            label: "Lists",
                            selectedListIds: $editedListIds,
                            availableLists: listService.lists,
                            onSave: saveLists,
                            showLabel: false
                        )
                    }
                }
                // The task id is in the header now — "<id> Details", tap to copy (AITD-647).
                // 7a. PROJECT STATE, for a task that actually has a board column (AITD-332 —
                // the iOS half of the Mac's AITD-327), in both display modes since AITD-555.
                //
                // After Lists and before the description on purpose: state belongs with WHERE
                // the task lives. The Who/Date/Priority/Lists order above is a cross-platform
                // contract (task c8a1ff51), so the row is appended after it, never interleaved.
                // Whether it appears at all is asked of `TaskDetailProjectStateRow`, which the
                // Mac asks too — the condition is not spelled here — and "does this task have a
                // column" of `isTaskInProject`, the same derivation the board uses.
                if showsProjectStateRow {
                    TwoColumnRow(label: NSLocalizedString("board.project_state", comment: ""),
                                 icon: "square.grid.2x2") {
                        // The SAME chips the project-mode quick changer offers, whose move goes
                        // through the core's board move, so this row and the board cannot come
                        // to disagree about which states exist or what moving to Done means.
                        ProjectStateQuickPicker(task: task, onMoved: {},
                                                onTaskUpdated: { self.task = $0 })
                    }
                }
                TaskDetailRelatedTasksRows(task: task, isReadOnly: isReadOnly) // 7b. WAITING ON, OCCURRENCES
                    .followsStoredLane($task, in: taskService)

                Divider()
                    .background(palette.border)

                // 8. Description
                if isReadOnly {
                    // View-only: Only show description if it exists
                    if !editedDescription.isEmpty {
                        ReadOnlyDescriptionRow(text: $editedDescription)
                    }
                } else {
                    InlineTextAreaEditor(
                        label: "Description",
                        text: $editedDescription,
                        placeholder: NSLocalizedString("task_edit.add_description", comment: "Add a description..."),
                        onSave: saveDescription, accessibilityIdentifier: "taskDetail.description",
                        offersFullScreen: true
                    )
                    .padding(.horizontal, Theme.spacing16)
                }

                TaskAttachmentSectionView(task: task)

                // 9. Timer moved into the comment footer (send slot while empty);
                // only the last-timer caption remains inline.
                if let lastTimerValue = task.lastTimerValue {
                    Text(String(format: NSLocalizedString("task_edit.last_timer", comment: "Last timer value"), lastTimerValue))
                        .font(.system(size: 14))
                        .foregroundColor(palette.textMuted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.spacing16)
                        .padding(.top, Theme.spacing4)
                }

                // Provenance: where a completed task was completed, when not Astrid.
                if task.completed, let src = task.completedSource, src != "astrid" {
                    let providerName = ["google": "Google Tasks", "github": "GitHub", "apple": "Apple Reminders"][src] ?? src
                    Text(String(format: NSLocalizedString("task_detail.completed_via", comment: "Completed via provider"), providerName))
                        .font(Theme.Typography.caption2())
                        .foregroundColor(palette.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.spacing16)
                        .padding(.top, Theme.spacing4)
                }

                // 9a. Parent task link (shown on subtasks, under the description)
                if let parentId = task.parentTaskId,
                   let parent = TaskService.shared.tasks.first(where: { $0.id == parentId }) {
                    Button { TaskPresenter.shared.showTask(parent) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.turn.up.left")
                                .font(.system(size: 13))
                            Text(NSLocalizedString("task_detail.parent_task", comment: "Parent task"))
                                .font(Theme.Typography.caption1())
                            Text(parent.title)
                                .font(Theme.Typography.caption1().weight(.medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Theme.spacing16)
                    .padding(.top, Theme.spacing8)
                }

                // 9b. Sub tasks
                SubtasksSectionView(parentTask: task, isReadOnly: isReadOnly)
                    .padding(.horizontal, Theme.spacing16)
                    .padding(.top, Theme.spacing8)

                // 10. Comments Section (input is handled separately in fixed position)
                CommentSectionViewEnhanced(taskId: task.id, hideInput: true)
                    .padding(.horizontal, Theme.spacing16)

                // Bottom anchor for scrolling after adding comments
                Color.clear
                    .frame(height: 1)
                    .id("bottom")

                // Extra space at bottom for comment input bar (safeAreaInset handles positioning)
                Spacer().frame(height: Theme.spacing12)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onReceive(NotificationCenter.default.publisher(for: .astridTaskDeleted)) { notification in
                // The open task was deleted (locally or by external sync) —
                // close the pane instead of showing a dead task.
                let ids = [notification.userInfo?["taskId"] as? String,
                           notification.userInfo?["resolvedTaskId"] as? String].compactMap { $0 }
                let myIds = [task.id, TaskService.shared.mappedRealTaskId(for: task.id)].compactMap { $0 }
                if !Set(ids).isDisjoint(with: myIds) {
                    if let onClose { onClose() } else { dismiss() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardVisible = true
                reevaluateCommentBar()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardVisible = false
                reevaluateCommentBar(after: 0)
            }
            .onChange(of: commentInputFocused) { _, _ in
                // Covers focus moving directly between fields with the keyboard
                // staying up (no willShow/willHide fires).
                reevaluateCommentBar()
            }
            .onAppear {
                // Set scroll actions for use elsewhere
                scrollToTopAction = {
                    withAnimation(.easeInOut(duration: AstridTokens.Motion.panelDuration)) {
                        proxy.scrollTo("top", anchor: .top)
                    }
                }
                scrollToBottomAction = {
                    withAnimation(.easeInOut(duration: AstridTokens.Motion.panelDuration)) {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }
            .withReferenceNavigation()
            .coordinateSpace(name: "scroll")
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await refreshTaskDetails()
            }
            .safeAreaInset(edge: .bottom) {
                // Fixed comment input above keyboard (like messaging apps).
                // Collapsed (state kept) while another input owns the keyboard.
                if !isReadOnly {
                  VStack(spacing: Theme.spacing4) {
                    RichTextInput(
                        placeholder: "Add a comment...",
                        listId: task.listIds?.first,
                        uploadContext: task.listIds?.first != nil ? ["listId": task.listIds!.first!] : ["taskId": task.id],
                        onSend: { content, type, fileIds in
                            _Concurrency.Task { await submitCommentFromRichInput(content: content, type: type, fileIds: fileIds) }
                        },
                        onTimerTap: { showTimer = true },
                        onAskForDecision: isReadOnly ? nil : { showingDecisionComposer = true }, // ADEV-189
                        focusReport: $commentInputFocused,
                        handBack: .init(taskId: task.id, post: submitCommentFromRichInput) { task = $0; editedAssigneeId = $0.assigneeId } // ADEV-360
                    )
                        .sheet(isPresented: $showingDecisionComposer) {
                            DecisionComposerView { md, to in _Concurrency.Task { await addDecision(md, to: to) } }.keyboardAwareModal()
                        }
                  }
                        .frame(height: hideCommentBar ? 0 : nil)
                        .clipped()
                        .opacity(hideCommentBar ? 0 : 1)
                        .allowsHitTesting(!hideCommentBar)
                        .background(
                            // Extend background to cover home indicator area
                            taskDetailsBackground
                                .ignoresSafeArea(edges: .bottom)
                        )
                }
            }
            .background(taskDetailsBackground)
        }
    }

    // MARK: - Theme Helpers

    /// Get base background color (ocean cyan for ocean theme)
    private func getBackgroundColor() -> Color {
        switch effectiveTheme {
        case .ocean:
            return Theme.Ocean.bgPrimary  // Ocean cyan base
        case .dark:
            return Theme.Dark.bgPrimary
        case .light, .auto:
            return Theme.bgPrimary
        }
    }

    /// Toolbar background color (matches content background)
    private var toolbarBackgroundColor: Color {
        switch effectiveTheme {
        case .ocean:
            // Ocean theme: cyan base with white overlay (same as content)
            return Color(red: 0.95, green: 0.98, blue: 0.99)  // Approximate ocean + white overlay
        case .dark:
            return Theme.Dark.bgPrimary
        case .light, .auto:
            return Theme.bgPrimary
        }
    }

    /// Task details background (matches main content background)
    /// Shared with the iPad panel and its arrow, so they cannot drift apart (AITD-627).
    private var taskDetailsBackground: TaskDetailsSurface {
        TaskDetailsSurface(theme: effectiveTheme)
    }

    // MARK: - View Components (cont.)

    /// Called by RichTextInput when user sends a comment
    private func submitCommentFromRichInput(content: String, type: Comment.CommentType, fileIds: [String]) async {
        // Resolve temp ids to real ones where the upload already landed; otherwise keep the
        // temp id — the enqueued upload→comment chain resolves it, and waiting here would
        // deadlock.
        let resolvedFileIds = fileIds.map { fileId -> String in
            if fileId.hasPrefix("temp_"), let real = AttachmentService.shared.getRealFileId(for: fileId) {
                return real
            }
            return fileId
        }

        // The API carries one fileId per comment, so several files become several comments;
        // the text rides the first. `type` from the input is ignored in favour of what the
        // batch decides, which is the same rule every input uses.
        let drafts = CommentAttachmentBatch.drafts(text: content,
                                                   fileIds: resolvedFileIds,
                                                   useMarkdown: type != .TEXT)
        guard !drafts.isEmpty else { return }

        // Each send is caught on its own: one failure must not abandon the files behind it.
        for draft in drafts {
            do {
                _ = try await CommentService.shared.createComment(
                    taskId: task.id,
                    content: draft.content,
                    type: draft.type,
                    fileId: draft.fileId,
                    parentCommentId: nil,
                    authorId: AuthManager.shared.userId
                )
            } catch {
                AppLog.debug("❌ [TaskDetailViewNew] Failed to submit comment: \(error) — kept as pending")
            }
        }

        NotificationCenter.default.post(name: .commentDidSync, object: nil, userInfo: ["taskId": task.id])

        try? await _Concurrency.Task.sleep(nanoseconds: 200_000_000)
        await MainActor.run { scrollToBottomAction?() }
    }

    /// A decision from the composer (ADEV-189): a comment, or after the description.
    private func addDecision(_ markdown: String, to destination: DecisionComposerView.Destination) async {
        guard destination == .comment else {
            editedDescription = DecisionDraft.append(markdown, to: editedDescription)
            return saveDescription()
        }
        await DecisionComposerView.post(markdown, taskId: task.id)
        try? await _Concurrency.Task.sleep(nanoseconds: 200_000_000)
        scrollToBottomAction?()
    }

    private var titleTextField: some View {
        TextField("Task title", text: $editedTitle, axis: .vertical)
            .font(.system(size: 19, weight: .medium))
            .foregroundColor(palette.textPrimary)
            .textFieldStyle(.plain)
            .disabled(isReadOnly)
            .focused($isTitleFocused).accessibilityIdentifier("taskDetail.title")
            .onChange(of: editedTitle) { _, newValue in
                // Detect return key press (newline) and dismiss keyboard
                if newValue.contains("\n") {
                    editedTitle = newValue.replacingOccurrences(of: "\n", with: "")
                    isTitleFocused = false
                }
            }
            .padding(Theme.spacing12)
            .background(palette.bgSecondary)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
    }

    // MARK: - Helper Methods

    private func refreshTaskDetails() async {
        // First, sync any pending attachments and comments (if online)
        if NetworkMonitor.shared.isConnected {
            AppLog.debug("🔄 [TaskDetailViewNew] Pull to refresh - draining outbox first...")
            await AppCore.shared.drainJournal()
        }

        do {
            // Fetch fresh task data from the API with force refresh
            let freshTask = try await taskService.fetchTask(id: task.id, forceRefresh: true)

            // Update local state variables with fresh data
            await MainActor.run {
                self.task = freshTask
                editedTitle = freshTask.title
                editedDescription = freshTask.description
                editedDueDate = freshTask.dueDateTime
                editedDueTime = freshTask.isAllDay ? nil : freshTask.dueDateTime
                editedRepeating = freshTask.repeating
                editedRepeatingData = freshTask.repeatingData
                editedRepeatFrom = freshTask.repeatFrom ?? .COMPLETION_DATE
                editedPriority = freshTask.priority

                // Compute listIds from lists array if not provided by API
                let computedListIds: [String]
                if let listIds = freshTask.listIds, !listIds.isEmpty {
                    computedListIds = listIds
                } else if let lists = freshTask.lists {
                    computedListIds = lists.map { $0.id }
                } else {
                    computedListIds = []
                }
                editedListIds = computedListIds

                editedAssigneeId = freshTask.assigneeId
                isCompleted = freshTask.completed
                isAllDay = freshTask.isAllDay
            }

            // Force-refresh comments too — CommentSectionViewEnhanced only reloads
            // off the .commentDidSync notification, which fires from inside fetchComments
            // after a network call. Without useCache: false here, pull-to-refresh would
            // never re-hit the network for comments.
            _ = try? await CommentService.shared.fetchComments(taskId: task.id, useCache: false)
        } catch {
            // Silent failure - just fail gracefully if offline
            AppLog.debug("⚠️ [TaskDetailViewNew] Failed to refresh task details: \(error)")
        }
    }

    /// Priority, assignee and Complete — everything that used to be its own row, behind the
    /// control that already depicts all three (42013da7).
    /// One control of the "When" row. Which controls appear, and on which line,
    /// is TaskWhenRowLayout's decision — not this view's.
    @ViewBuilder
    private func whenControl(_ control: TaskWhenControl) -> some View {
        switch control {
        case .date:
            InlineDatePicker(
                label: NSLocalizedString("tasks.due_date", comment: ""),
                date: $editedDueDate,
                onSave: saveDueDate,
                showLabel: false,
                isAllDay: isAllDay,
                compact: true
            )
        case .time:
            InlineTimePicker(
                label: "Time",
                time: $editedDueTime,
                onSave: saveDueTime,
                showLabel: false,
                compact: true
            )
        case .repeatPattern:
            InlineRepeatPicker(
                label: NSLocalizedString("repeating.title", comment: ""),
                repeatPattern: $editedRepeating,
                repeatFrom: $editedRepeatFrom,
                repeatingData: $editedRepeatingData,
                onSave: saveRepeating,
                onSaveCustom: saveCustomRepeating, dueDate: isAllDay ? editedDueDate : (editedDueTime ?? editedDueDate), isAllDay: isAllDay,
                showLabel: false,
                compact: true
            )
        }
    }

    /// Whether task details carry a board-state row (AITD-332).
    ///
    /// Both halves are shared rules rather than conditions written here: `isTaskInProject` is the
    /// board's own derivation of "does this task have a column", and `TaskDetailProjectStateRow`
    /// is the Mac's rule for when a detail view shows the row. Neither is restated, so the phone,
    /// the Mac and the board cannot drift into three answers.
    private var showsProjectStateRow: Bool {
        TaskDetailProjectStateRow.isVisible(isInProject: isTaskInProject(task, lists: listService.lists),
                                            isReadOnly: isReadOnly)
    }

    private func toggleCompletion() {
        // Completing a parent with open subtasks? Offer bulk completion first
        // (feature request 26170974: "mark all sub-tasks as complete").
        if !isCompleted && !openSubtasks.isEmpty {
            showingCompleteSubtasksPrompt = true
            return
        }
        performCompletion(alsoCompleteSubtasks: false)
    }

    private var openSubtasks: [Task] {
        TaskService.shared.tasks.filter { $0.parentTaskId == task.id && !$0.completed }
    }

    private func performCompletion(alsoCompleteSubtasks: Bool) {
        // Complete subtasks FIRST, each through completeTask (canonical control
        // point — repeating subtasks roll forward instead of just closing).
        if alsoCompleteSubtasks {
            let toComplete = openSubtasks
            _Concurrency.Task {
                for sub in toComplete { await AppActions.setCompleted(sub, true) }
            }
        }

        // Optimistic UI update
        isCompleted.toggle()

        // CRITICAL: Propagate ALL edited fields that affect repeat rollover
        // before handing off to TaskService. If the user changed the due
        // date, time, all-day flag, or repeat configuration in the detail
        // view but hasn't saved yet, `task` still holds the old values. The
        // repeat calculator anchors on these fields, so stale values produce
        // the wrong next occurrence.
        var taskWithEdits = task
        taskWithEdits.repeating = editedRepeating
        taskWithEdits.repeatingData = editedRepeatingData
        taskWithEdits.repeatFrom = editedRepeatFrom
        taskWithEdits.isAllDay = isAllDay
        // For timed tasks, editedDueTime carries the full datetime; for
        // all-day tasks, editedDueDate is the source of truth.
        taskWithEdits.dueDateTime = isAllDay ? editedDueDate : (editedDueTime ?? editedDueDate)

        // Sync to server in background
        _Concurrency.Task {
            do {
                let updatedTask = try await taskService.completeTask(id: task.id, completed: isCompleted, task: taskWithEdits)

                // For repeating tasks, server may roll forward (set completed back to false)
                // Update local state to match server response
                await MainActor.run {
                    isCompleted = updatedTask.completed

                    // Also update other fields that may have changed (due date for repeating tasks)
                    editedDueDate = updatedTask.dueDateTime
                    editedDueTime = updatedTask.isAllDay ? nil : updatedTask.dueDateTime

                    editedRepeating = updatedTask.repeating
                    editedRepeatingData = updatedTask.repeatingData

                    // Only set repeatFrom if task is still repeating
                    if updatedTask.repeating != nil && updatedTask.repeating != .never {
                        editedRepeatFrom = updatedTask.repeatFrom ?? .COMPLETION_DATE
                    } else {
                        editedRepeatFrom = nil
                        editedRepeatingData = nil
                    }
                }
            } catch {
                // Say so, and put the checkbox back (ADEV-1590).
                await MainActor.run {
                    AppErrorCenter.shared.report(AppActions.completionContext(isCompleted), error)
                    isCompleted.toggle()
                }
            }
        }
    }

    private func saveTitle() {
        guard editedTitle != task.title else { return }
        _Concurrency.Task {
            // Custom repeating saves use TaskService's server-first path to
            // avoid optimistic view recreation during inline editing.
            if editedRepeating == .custom {
                let request = UpdateTaskRequest(title: editedTitle)
                _ = try? await taskService.updateTaskOnServer(taskId: task.id, updates: request)
            } else {
                _ = try? await taskService.updateTask(taskId: task.id, title: editedTitle, task: task)
            }
        }
    }

    private func saveDescription() {
        guard editedDescription != task.description else { return }
        _Concurrency.Task {
            // Custom repeating saves use TaskService's server-first path to
            // avoid optimistic view recreation during inline editing.
            if editedRepeating == .custom {
                let request = UpdateTaskRequest(description: editedDescription)
                _ = try? await taskService.updateTaskOnServer(taskId: task.id, updates: request)
            } else {
                _ = try? await taskService.updateTask(taskId: task.id, description: editedDescription, task: task)
            }
        }
    }

    private func saveDueDate() {
        _Concurrency.Task {
            // If removing the due date, also clear repeating settings (matching web behavior)
            if editedDueDate == nil {
                editedRepeating = .never
                editedRepeatingData = nil
                editedDueTime = nil  // Also clear time when clearing date

                await MainActor.run {
                    isAllDay = true  // No date = all-day by default
                }

                // Use Date.distantPast as sentinel to signal "clear the date"
                _ = try? await taskService.updateTask(
                    taskId: task.id,
                    when: Date.distantPast,
                    whenTime: Date.distantPast,
                    repeating: "never",
                    repeatingData: nil,
                    task: task
                )
            } else {
                // If there's no time, it's an all-day task
                if editedDueTime == nil {
                    await MainActor.run {
                        isAllDay = true
                    }
                }

                // A timed task: the picker moved it to the new day at its own time (DayPick), so it
                // is saved AS timed. A bare day turned it all-day on the old day (AITD-635).
                let keepsTime = !isAllDay && editedDueTime != nil
                if keepsTime { await MainActor.run { editedDueTime = editedDueDate } }
                if editedRepeating == .custom {
                    await saveDirectToAPI()
                } else if keepsTime, let due = editedDueDate {
                    _ = try? await taskService.updateTask(taskId: task.id, dueDateTime: due, isAllDay: false, task: task)
                } else {
                    _ = try? await taskService.updateTask(
                        taskId: task.id,
                        when: editedDueDate,
                        whenTime: nil,  // an all-day date: the day alone
                        task: task
                    )
                }

                // Check if we should prompt user to enable push notifications
                // This prompts 3 times initially, then once per month thereafter
                await notificationPromptManager.checkAndPromptAfterDateSet()
            }
        }
    }

    /// Server-first save for custom repeating tasks. This stays behind
    /// TaskService while avoiding optimistic view recreation during save.
    private func saveDirectToAPI() async {
        guard let dueDate = editedDueDate else { return }

        // Format date for API
        var dueDateTimeString: String
        if isAllDay {
            // Normalize to UTC midnight for all-day tasks
            var utcCalendar = Calendar(identifier: .gregorian)
            utcCalendar.timeZone = TimeZone(identifier: "UTC")!
            let startOfDay = utcCalendar.startOfDay(for: dueDate)
            dueDateTimeString = WireDate.dueDateString(from: startOfDay)
        } else if let time = editedDueTime {
            dueDateTimeString = WireDate.dueDateString(from: time)
        } else {
            var utcCalendar = Calendar(identifier: .gregorian)
            utcCalendar.timeZone = TimeZone(identifier: "UTC")!
            let startOfDay = utcCalendar.startOfDay(for: dueDate)
            dueDateTimeString = WireDate.dueDateString(from: startOfDay)
        }

        let request = UpdateTaskRequest(
            dueDateTime: dueDateTimeString,
            isAllDay: isAllDay
        )

        do {
            _ = try await taskService.updateTaskOnServer(taskId: task.id, updates: request)
        } catch {
            AppLog.debug("⚠️ [TaskDetailViewNew] Server-first save failed: \(error)")
            // Silent failure - data will sync on next refresh
        }
    }

    private func savePriority() {
        guard editedPriority != task.priority else { return }
        _Concurrency.Task {
            // Custom repeating saves use TaskService's server-first path to
            // avoid optimistic view recreation during inline editing.
            if editedRepeating == .custom {
                let request = UpdateTaskRequest(priority: editedPriority.rawValue)
                _ = try? await taskService.updateTaskOnServer(taskId: task.id, updates: request)
            } else {
                _ = try? await taskService.updateTask(taskId: task.id, priority: editedPriority.rawValue, task: task)
            }
        }
    }

    private func saveDueTime() async {
        _Concurrency.Task {
            guard let date = editedDueDate else { return }

            if let time = editedDueTime {
                // Extract date components based on current all-day state
                let dateComponents: DateComponents

                if isAllDay {
                    // All-day → timed: Extract UTC components from UTC midnight date
                    var utcCalendar = Calendar(identifier: .gregorian)
                    utcCalendar.timeZone = TimeZone(identifier: "UTC")!
                    dateComponents = utcCalendar.dateComponents([.year, .month, .day], from: date)
                } else {
                    // Timed → timed: Extract LOCAL components to preserve date
                    let localCalendar = Calendar.current
                    dateComponents = localCalendar.dateComponents([.year, .month, .day], from: date)
                }

                // Extract LOCAL time components (hour, minute) - user's intended time
                let localCalendar = Calendar.current
                let timeComponents = localCalendar.dateComponents([.hour, .minute], from: time)

                // Combine: extracted date + local time = user's intended datetime
                var combined = DateComponents()
                combined.year = dateComponents.year
                combined.month = dateComponents.month
                combined.day = dateComponents.day
                combined.hour = timeComponents.hour
                combined.minute = timeComponents.minute
                combined.timeZone = localCalendar.timeZone  // User's timezone

                if let combinedDate = localCalendar.date(from: combined) {
                    // Update state immediately
                    await MainActor.run {
                        editedDueDate = combinedDate
                        isAllDay = false  // Now it's a timed task
                    }

                    // Custom repeats use TaskService's server-first path.
                    // to prevent view recreation crashes during save
                    if editedRepeating == .custom {
                        await saveDirectToAPI()
                    } else {
                        // Send update to server
                        _ = try? await taskService.updateTask(
                            taskId: task.id,
                            when: combinedDate,
                            whenTime: combinedDate,
                            task: task
                        )
                    }
                }
            } else {
                // Time cleared - convert back to all-day task
                // CRITICAL: Update editedDueDate to UTC midnight
                // This ensures the date picker displays correctly when isAllDay becomes true
                // Use fresh Gregorian calendar to avoid device settings interference
                var utcCalendar = Calendar(identifier: .gregorian)
                utcCalendar.timeZone = TimeZone(identifier: "UTC")!

                // Extract current date components from the local date
                let localCalendar = Calendar.current
                let dateComponents = localCalendar.dateComponents([.year, .month, .day], from: date)

                // Create UTC midnight date with same calendar day
                if let utcMidnight = utcCalendar.date(from: dateComponents) {
                    await MainActor.run {
                        editedDueDate = utcMidnight
                        isAllDay = true  // Now it's an all-day task
                    }

                    // Custom repeats use TaskService's server-first path.
                    if editedRepeating == .custom {
                        await saveDirectToAPI()
                    } else {
                        _ = try? await taskService.updateTask(
                            taskId: task.id,
                            when: utcMidnight,
                            whenTime: Date.distantPast,  // Clear time
                            task: task
                        )
                    }
                } else {
                    await MainActor.run {
                        isAllDay = true  // Now it's an all-day task
                    }

                    // Custom repeats use TaskService's server-first path.
                    if editedRepeating == .custom {
                        await saveDirectToAPI()
                    } else {
                        _ = try? await taskService.updateTask(
                            taskId: task.id,
                            when: date,
                            whenTime: Date.distantPast,  // Clear time
                            task: task
                        )
                    }
                }
            }
        }
    }

    private func saveRepeating() async {
        _Concurrency.Task {
            let repeatingString = editedRepeating?.rawValue ?? "never"
            // Only send repeatingData if repeating is 'custom', otherwise clear it
            let dataToSend = (editedRepeating == .custom) ? editedRepeatingData : nil
            // Only send repeatFrom if repeating is not 'never'
            let repeatFromString = (editedRepeating != nil && editedRepeating != .never) ? editedRepeatFrom?.rawValue : nil
            _ = try? await taskService.updateTask(
                taskId: task.id,
                repeating: repeatingString,
                repeatingData: dataToSend,
                repeatFrom: repeatFromString,
                task: task
            )
        }
    }

    /// Direct save for custom repeating patterns - bypasses TaskService optimistic update
    /// to prevent view recreation crashes during save
    private func saveCustomRepeating(_ repeating: Task.Repeating, _ repeatFromMode: Task.RepeatFromMode, _ data: CustomRepeatingPattern?) async {
        // Update local state
        editedRepeating = repeating
        editedRepeatFrom = repeatFromMode
        editedRepeatingData = data

        // Use TaskService's server-first path to prevent view hierarchy churn.
        let taskId = task.id
        do {
            let request = UpdateTaskRequest(
                repeating: repeating.rawValue,
                repeatingData: data,
                repeatFrom: repeatFromMode.rawValue
            )
            _ = try await taskService.updateTaskOnServer(taskId: taskId, updates: request)
        } catch {
            AppLog.debug("⚠️ [TaskDetailViewNew] Failed to save custom repeating: \(error)")
            // Silent failure - data will sync on next refresh
        }
    }

    private func saveLists() async {
        _Concurrency.Task {
            try? await taskService.updateTaskLists(taskId: task.id, listIds: editedListIds)
        }
    }

    private func saveAssignee(_ assigneeId: String?) async {
        _Concurrency.Task {
            // Convert nil to empty string to signal unassignment
            // nil = don't update, "" = unassign, "userId" = assign
            let assigneeIdForUpdate = assigneeId ?? ""
            _ = try? await taskService.updateTask(taskId: task.id, assigneeId: assigneeIdForUpdate, task: task)
        }
    }

    // MARK: - Read-Only Helpers

    private func formatDateReadOnly(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none

        // For all-day tasks, use UTC timezone to show correct date
        if isAllDay {
            formatter.timeZone = TimeZone(identifier: "UTC")
        }

        return formatter.string(from: date)
    }

    private func priorityText(_ priority: Task.Priority) -> String {
        switch priority {
        case .none:
            return "None"
        case .low:
            return "Low"
        case .medium:
            return "Medium"
        case .high:
            return "High"
        }
    }
}

#Preview {
    NavigationStack {
        TaskDetailViewNew(task: Task(
            id: "1",
            title: "Sample Task",
            description: "This is a sample task",
            creatorId: "user1",
            isAllDay: false,
            repeating: .never,
            priority: .high,
            isPrivate: false,
            completed: false
        ))
    }
}
