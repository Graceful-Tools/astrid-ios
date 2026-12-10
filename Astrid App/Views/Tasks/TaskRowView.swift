import SwiftUI

struct TaskRowView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.usesSplitLayout) private var usesSplitLayout
    @Environment(\.selectedRowReporter) private var selectedRowReporter
    @AppStorage("themeMode") private var themeMode: String = "ocean"
    @EnvironmentObject var authManager: AuthManager
    /// The lists decide whether the task is on a board at all (the status pill, AITD-613).
    @ObservedObject private var listService = ListService.shared

    private var leadingKind: TaskLeadingControl {
        TaskLeadingControl.kind(assigneeId: task.assigneeId,
                                currentUserId: authManager.currentUser?.id,
                                completed: task.completed,
                                surface: surface)
    }

    /// Whether the leading control is a face rather than a checkbox or the unassigned mark.
    private var showsAssigneeFace: Bool {
        if case .avatar = leadingKind { return true }
        return false
    }

    /// Whether the leading control opens the quick changer instead of completing.
    ///
    /// Asked of the SHARED rule rather than spelled here, because a board card and a list row
    /// answer it differently: this view draws BOTH (the board's cards are this row inside card
    /// chrome), and "the checkbox completes" on a board card is the trapdoor task 9be8cb1b
    /// removed from the board (task f9d7ed42).
    private var opensQuickChanger: Bool {
        TaskLeadingControl.action(surface: surface,
                                  assigneeId: task.assigneeId,
                                  currentUserId: authManager.currentUser?.id,
                                  completed: task.completed) == .openPicker
    }

    @State private var showingQuickChanger = false
    /// The checkbox pop on the tap that completes (DS16, ADEV-163) — the Mac's, from the same token.
    @State private var checkPop = false

    /// One decision for all three faces. Each branch used to complete the task directly, which
    /// is why "same behavior as task details" could not simply be switched on — the rule was
    /// written three times inside one view.
    /// A small outlined label beside the title: won't-do (AITD-496), sync state (AITD-491).
    private func titleChip(_ labelKey: String, identifier: String) -> some View {
        titleChip(verbatim: NSLocalizedString(labelKey, comment: ""), identifier: identifier)
    }

    private func titleChip(verbatim label: String, identifier: String) -> some View {
        let muted = effectiveTheme == "dark" ? Theme.Dark.textMuted : Theme.textMuted
        return Text(verbatim: label)
            .font(Theme.Typography.caption1())
            .foregroundColor(muted)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(muted.opacity(0.5), lineWidth: 1))
            .accessibilityIdentifier(identifier)
    }

    private func handleLeadingTap() {
        if opensQuickChanger {
            showingQuickChanger = true
            return
        }
        // Haptics only where the tap actually finishes something. Firing a success
        // notification for "opened a popover" is a small lie the hand can feel.
        if task.completed {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        // The pop answers the tap even when completing re-sorts the row away. None under Reduce
        // Motion (AITD-624).
        if ReducedMotion.allowsPop() {
            checkPop = true
            DispatchQueue.main.asyncAfter(deadline: .now() + AstridTokens.Motion.fastDuration) {
                checkPop = false
            }
        }
        onToggle()
    }

    let task: Task
    let onToggle: () -> Void
    var isViewingFeaturedPublicList: Bool = false
    var onCopy: (() -> Void)? = nil
    var isSelected: Bool = false
    var compactMode: Bool = false  // When true, truncate title to single line (used when details panel is visible)
    /// List ids the surrounding view already conveys (current list,
    /// current board column's status list, etc.) — filtered out of
    /// the chip set so the row doesn't surface redundant noise.
    var hiddenListIds: Set<String> = []
    /// When true, the row draws NO background / border / clip — the
    /// host (e.g. a board card) provides the single card chrome.
    /// Without this a board card showed two nested borders.
    var embeddedInCard: Bool = false
    /// Which surface this row is standing in. A board card is the same view in card chrome,
    /// and its leading control means something different there (task f9d7ed42) — `embeddedInCard`
    /// is about chrome and is deliberately not reused to answer a behaviour question.
    var surface: TaskLeadingControlSurface = .listRow
    /// The project view a list row stands in (ADEV-765): its row carries the status pill, worked
    /// out from the cached task because the row's `lists` are the core's chips.
    var viewingProjectId: String? = nil
    /// The long-press menu's selection items (ADEV-750); empty where the host has no selection.
    var selectionMenu: [TouchSelection.MenuItem] = []
    var onSelectionMenu: ((TouchSelection.MenuItem) -> Void)? = nil

    // Effective theme - Auto resolves to Light or Dark based on time of day
    private var effectiveTheme: String {
        ThemeMode.resolvedName(themeMode, colorScheme: colorScheme)
    }

    // Check if task belongs to any PUBLIC list
    private var isPublicListTask: Bool {
        task.lists?.contains(where: { $0.privacy == .PUBLIC }) ?? false
    }

    /// The id wins over the embedded `assignee`, which is left stale by a reassignment
    /// (AITD-442); a minimal User from the id still reaches UserImageCache for a photo.
    private var effectiveAssignee: User? {
        AssigneeResolver.resolve(task: task)
    }

    var body: some View {
        // Control | gap | text: the text column the list header's title shares (ADEV-454).
        HStack(alignment: .center, spacing: RowTextColumn.gap) {
            // Where the quick picker opens (AITD-397: "Arrow on Right of popover, pointing Left
            // at the checkbox" — the third report on this arrow).
            //
            // Anchored to the checkbox, `arrowEdge: .leading`: on iOS that is the edge of the
            // POPOVER the arrow sits on, so the picker opens to the checkbox's right with its
            // arrow on its own left edge, aimed at the control that was tapped. AITD-393 and
            // AITD-395 both read the value as the edge of the ANCHOR (the Mac meaning) and asked
            // for `.trailing`, which put the arrow on the popover's right and the popover off the
            // left of the screen. `QuickPickerGeometry.arrowEdge` has the measurement.
            //
            // The picker is a fixed 280pt and covers the card from any anchor; clearing the card
            // would mean going above/below (the AITD-391 complaint) or a much narrower popover,
            // which is a design call, not a fix.
            leadingControl
                .scaleEffect(ReducedMotion.popScale(checkPop))
                .animation(ReducedMotion.standardSpring(), value: checkPop)
                .popover(isPresented: $showingQuickChanger,
                         arrowEdge: QuickPickerGeometry.arrowEdge) {
                    TaskQuickChanger(task: task, onDismiss: { showingQuickChanger = false })
                        // Without this it stops being a popover on iPhone and becomes a sheet,
                        // which has no anchor at all.
                        .presentationCompactAdaptation(.popover)
                }

            // Task content
            VStack(alignment: .leading, spacing: 6) {
                // Title - 10% larger than standard (17pt × 1.1 = 19pt)
                // In compact mode (details panel visible), truncate to single line
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                    Text(task.title)
                        .font(.system(size: 19, weight: .medium))
                        .lineSpacing(-1)
                        .lineLimit(compactMode ? 1 : nil)
                        .truncationMode(.tail)
                        .strikethrough(task.completed)
                        .foregroundColor(
                            task.completed
                                ? (effectiveTheme == "dark" ? Theme.Dark.textMuted : Theme.textMuted)
                                : (effectiveTheme == "dark" ? Theme.Dark.textPrimary : Theme.textPrimary)
                        )
                    // Closed as won't-do reads differently from done (AITD-496, web's
                    // `tasks.wontDoChip`). Nothing draws for a task that was simply completed.
                    if ClosedReason.isCanceled(task) {
                        titleChip(ClosedReason.chipLabelKey, identifier: "taskRow.wontDoChip")
                    }
                    // Made on a GitHub board and not all written there yet (AITD-491).
                    if let mark = TaskSyncState.mark(for: task) {
                        titleChip(TaskSyncState.chipLabelKey(for: mark), identifier: "taskRow.syncChip")
                    }
                    // The GitHub issue a task on a GitHub board is, `repo#N`; opens it (AITD-491).
                    if let label = task.remote?.chipLabel, let url = task.remote?.pageURL {
                        Link(destination: url) { titleChip(verbatim: label, identifier: "taskRow.remoteChip") }
                    }
                }

                // Combined metadata row: date first (left), then lists - matching web
                // Drop the row entirely when there's nothing useful to show
                // (no chips after context-filtering AND no due date). Without
                // this, a task whose only list IS the currently-viewed list
                // would leave an empty metadata strip beneath the title and
                // the title wouldn't vertically center in the row.
                let chipLists = chipListsForTaskRow(task.lists, hiddenListIds: hiddenListIds)
                let hasDateToShow = task.dueDateTime != nil && !isPublicListTask
                // The task id, muted, on board cards only (AITD-437, spec §7) — never in a list.
                let boardIdentifier = surface == .boardCard ? TaskIdentifiers.boardCardLabel(for: task) : nil
                // A card's "New question" pill, right after the id (ADEV-550; order: BoardCardMeta).
                let boardQuestion = surface == .boardCard ? TaskAttention.badge(for: task, viewerId: AuthManager.shared.userId) : nil
                // The board column as a coloured pill, on list rows only (AITD-613) — a board
                // card's column header already says it — and only in a view of the task's own
                // board, never My Tasks (ADEV-720).
                let boardStatus = surface == .boardCard ? nil
                    : viewingProjectId.map { projectId in
                        TaskBoardStatus.inProject(TaskService.shared.tasksById[task.id] ?? task, projectId: projectId,
                                                  lists: listService.lists,
                                                  projects: ProjectService.shared.projects)
                    } ?? TaskBoardStatus.inView(task, viewingListIds: hiddenListIds,
                                             lists: listService.lists,
                                             projects: ProjectService.shared.projects)
                // A card's status notes share this row with the id, never a line of their own
                // (ADEV-743, ADEV-744; order: BoardCardMeta): the Done card's "✓ on Dec 9" pill
                // (Jon, 2026-11-19), "In progress · 12m" (ADEV-723) and an escalation's reason.
                // A list row draws none of them.
                let boardCompletedOn = surface == .boardCard ? CompletedOnLabel.text(for: task) : nil
                let boardWorking = surface == .boardCard && TaskWorkingLine.line(for: task) != nil
                let boardAttention = surface == .boardCard && TaskAttention.line(for: task) != nil
                if !chipLists.isEmpty || hasDateToShow || boardIdentifier != nil || boardQuestion != nil
                    || boardStatus != nil || boardCompletedOn != nil || boardWorking || boardAttention {
                    // Wraps to a second line when the items don't fit, and an item wider than the
                    // whole row truncates (ADEV-690: as one HStack the id and pill kept their
                    // width and the date wrapped one letter per line).
                    FlowLayout(spacing: Theme.spacing8, rowSpacing: Theme.spacing4) {
                        if let boardIdentifier {
                            Text(boardIdentifier)
                                .font(Theme.Typography.subheadline())
                                .foregroundColor(effectiveTheme == "dark" ? Theme.Dark.textMuted : Theme.textMuted)
                                .lineLimit(1)
                        }
                        if let boardCompletedOn {
                            CompletedOnPill(text: boardCompletedOn)
                                .font(Theme.Typography.subheadline())
                        }
                        if boardQuestion != nil {
                            BoardQuestionBadge(task: task)
                                .font(Theme.Typography.caption2())
                        }
                        if boardWorking {
                            BoardWorkingLine(task: task)
                        }
                        if boardAttention {
                            BoardAttentionLine(task: task)
                        }
                        // Date/Time (left side, plain text) - hide for public list tasks
                        // Use dueDateTime + isAllDay to determine display
                        if !isPublicListTask {
                            if let dueDateTime = task.dueDateTime {
                                if task.isAllDay {
                                    // All-day task - show relative date (Today/Tomorrow/etc) using UTC calendar
                                    Text(DueDateLabel.rowMediumText(for: dueDateTime, isAllDay: true))
                                        .font(Theme.Typography.subheadline()) // 15pt
                                        .foregroundColor(effectiveTheme == "dark" ? Theme.Dark.textMuted : Theme.textMuted)
                                        .lineLimit(1)
                                } else {
                                    // Timed task - show date + time (local timezone)
                                    Text(formatDateTimeShort(dueDateTime))
                                        .font(Theme.Typography.subheadline()) // 15pt
                                        .foregroundColor(effectiveTheme == "dark" ? Theme.Dark.textMuted : Theme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                        }

                        if let boardStatus {
                            TaskBoardStatusPill(status: boardStatus)
                                .font(Theme.Typography.subheadline())
                        }

                        // Lists (after date) - only show when full list objects are available.
                        // Status lists ("Ready"/"Doing"/"Waiting") are filtered out so the
                        // regular project list survives `prefix(2)`; status only makes sense
                        // inside the board view, not the flat list.
                        // Each chip is its own item in the flow, so the second one can wrap.
                        if !chipLists.isEmpty {
                                ForEach(chipLists.prefix(2)) { list in
                                    HStack(spacing: 4) {
                                        // A tag (label, milestone, sprint) draws its own glyph
                                        // (AITD-506); a list's icon follows its privacy.
                                        if let tagSymbol = list.tagSymbolName {
                                            Image(systemName: tagSymbol)
                                                .font(.system(size: 12))
                                                .foregroundColor(Color(hex: list.displayColor) ?? Theme.accent)
                                        } else if list.privacy == .PUBLIC {
                                            Image(systemName: "globe")
                                                .font(.system(size: 12))
                                                .foregroundColor(.green)
                                        } else if let members = list.listMembers, members.count > 1 {
                                            Image(systemName: "person.2")
                                                .font(.system(size: 12))
                                                .foregroundColor(Theme.accent)
                                        } else {
                                            Image(systemName: "number")
                                                .font(.system(size: 12))
                                                .foregroundColor(Color(hex: list.displayColor) ?? Theme.accent)
                                        }

                                        Text(list.name)
                                            .font(Theme.Typography.subheadline()) // 15pt (was 12pt)
                                            .lineLimit(1)
                                    }
                                    .foregroundColor(effectiveTheme == "dark" ? Theme.Dark.textSecondary : Theme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(getBadgeBackground())
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(getBorderColor(), lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                if chipLists.count > 2 {
                                    Text("+\(chipLists.count - 2)")
                                        .font(Theme.Typography.subheadline())
                                        .foregroundColor(effectiveTheme == "dark" ? Theme.Dark.textMuted : Theme.textMuted)
                                }
                        }
                    }
                    // Consistent height for metadata row - matches badge height (15pt font + 8pt padding)
                    .frame(minHeight: 27)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Spacer()
        }
        // Board cards: 12pt vertical, 10pt horizontal. The horizontal
        // inset is cut by the same amount the card's outer margin grew
        // (LazyVStack padding in BoardColumnView) so the checkbox stays
        // put while the card itself gets narrower. List view: 14 / 16.
        .padding(.vertical, embeddedInCard ? AstridTokens.Layout.Comfortable.boardCardPaddingY : 14)
        // A board card's leading padding puts its checkbox and title in the list's columns
        // (BoardColumnGeometry, ADEV-483); its trailing side keeps the card padding.
        .padding(.leading, embeddedInCard ? BoardColumnGeometry.cardLeadingPadding : RowTextColumn.paddingX)
        .padding(.trailing, embeddedInCard ? AstridTokens.Layout.Comfortable.boardCardPaddingX : RowTextColumn.paddingX)
        .frame(minHeight: 76)  // Min height: title(~22pt) + spacing(6pt) + metadata(~18pt) + padding(28pt)
        .background(
            // Main card background. Suppressed when embedded in a board card — the host
            // supplies the single card background there.
            ZStack {
                if !embeddedInCard {
                    cardBackground
                }
            }
        )
        // The arrow to the details belongs to the PANEL now, as on the Mac and web (AITD-607):
        // the row only says where it is, and the panel points at it and follows it.
        .background {
            if isSelected && usesSplitLayout, let selectedRowReporter {
                GeometryReader { g in
                    let midY = g.frame(in: .global).midY
                    Color.clear
                        .onAppear { selectedRowReporter.report(taskId: task.id, midY: midY) }
                        .onChange(of: midY) { _, y in selectedRowReporter.report(taskId: task.id, midY: y) }
                        .onDisappear { selectedRowReporter.clear(taskId: task.id) }
                }
            }
        }
        .contentShape(Rectangle())
        .overlay(
            // Card border with rounded corners. Suppressed when
            // embedded in a board card so there's just ONE border.
            RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.rowRadius)
                .stroke(
                    embeddedInCard
                        ? Color.clear
                        : (isSelected ? DetailPanelChrome.selectionOutlineColor : getBorderColor()),
                    lineWidth: isSelected ? Self.selectedBorderWidth : 0.5
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: AstridTokens.Layout.Comfortable.rowRadius))
        // Lets a UI test say "a task row" and mean it (task 44a9cea5).
        //
        // The suite had no way to name one. It asked for `app.cells`, which also returns the
        // sidebar's rows — and those stay in the accessibility tree with on-screen coordinates
        // while the sidebar is closed, so neither ordering nor hittability separates them. Tests
        // tapped the account button, task detail never opened, and the reported reason ("No
        // tasks found", "Task detail did not appear") pointed at the app rather than at the
        // query. One identifier removes the whole class of guessing.
        .accessibilityIdentifier(TaskRowView.accessibilityIdentifier)
        // VoiceOver says "selected", and a UI test can see the selection (ADEV-750).
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // Long-press → "Copy task id", whenever the task has one (AITD-437, spec §7).
        .contextMenu {
            // Select several by touch (ADEV-750): Select, or the actions on the whole selection.
            ForEach(selectionMenu, id: \.self) { item in
                Button(role: item.isDestructive ? .destructive : nil) {
                    onSelectionMenu?(item)
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                }
            }
            if TaskIdentifiers.canCopy(identifier: task.identifier), let identifier = task.identifier {
                Button {
                    UIPasteboard.general.string = identifier
                } label: {
                    Label(NSLocalizedString("tasks.taskId.copy", comment: ""), systemImage: TaskIdentifiers.symbolName)
                }
            }
        }
    }

    /// The selected row's outline — the same one the iPad details panel wears (AITD-607).
    static let selectedBorderWidth: CGFloat = DetailPanelChrome.selectionOutlineWidth

    /// What a UI test matches on to find task rows. Referenced by `UITestLaunch.taskRows`.
    static let accessibilityIdentifier = "taskRow"

    // MARK: - Theme Helpers

    /// Card background with support for Liquid Glass theme
    @ViewBuilder
    private var cardBackground: some View {
        if effectiveTheme == "light" {
            // Light theme: Use material blur for glass effect
            if isSelected {
                // Selected state: thicker glass with accent tint
                ZStack {
                    Theme.LiquidGlass.accentGlassTint
                    Rectangle()
                        .fill(Theme.LiquidGlass.secondaryGlassMaterial)
                }
            } else {
                // Normal state: ultra-thin glass
                Rectangle()
                    .fill(Theme.LiquidGlass.primaryGlassMaterial)
            }
        } else {
            // Other themes: solid backgrounds
            getCardBackground()
        }
    }

    /// The 34pt control at the head of the row: a copy button on a public list, the
    /// assignee's face, the unassigned mark, or the completion checkbox.
    ///
    /// A view of its own because the quick picker hangs off it (AITD-391, restored in AITD-395)
    /// and because the row's leading slot has four shapes that inline crowded the body.
    @ViewBuilder private var leadingControl: some View {
        // For public list tasks, show copy button instead of checkbox
        if isPublicListTask {
            Button(action: {
                // Haptic feedback
                let impact = UIImpactFeedbackGenerator(style: .medium)
                impact.impactOccurred()
                onCopy?()
            }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.gray.opacity(0.4), lineWidth: 2)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.clear)
                        )
                        .frame(width: 34, height: 34)

                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(Color.gray)
                }
            }
            .buttonStyle(.plain)
        }
        // Show a face whenever the SHARED helper says this control is an avatar.
        //
        // This used to spell the rule itself — "assigned to someone other than the current
        // user" — which is why project mode did not reach it: in project mode YOUR OWN
        // task shows your photo too (task 132d7b3f), and a condition written out here
        // could not know that. Asking `TaskLeadingControl` instead means the row follows
        // the mode without the row knowing what the modes are.
        else if let assignee = effectiveAssignee,
           showsAssigneeFace {
            // Show assignee avatar instead of checkbox for shared list tasks.
            // A repeating task puts the photo, round, inside the repeat arrows (AITD-602) —
            // the same arrows your own repeating checkbox shows.
            //
            // A Button, like the other three shapes. It was a tap gesture on an image, which
            // was not a control at all: once a board card showed your own face (ADEV-455) the
            // card had no button beside its title, so VoiceOver had nothing to activate and the
            // board's UI journey could not find the quick changer (ADEV-498).
            Button(action: { handleLeadingTap() }) {
                Group {
                    if showsRepeatFrame {
                        RepeatFramedMark(priority: task.priority) {
                            assigneePhoto(assignee, initialsSize: 14)
                        }
                    } else {
                        assigneePhoto(assignee, initialsSize: 14)
                            .frame(width: 34, height: 34)
                            // Rounded rectangle with a priority-colored border — matches the
                            // web's assigned-task avatar (rounded-lg square, border-2).
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(priorityColor, lineWidth: 2)
                            )
                    }
                }
                .assigneeOverflowBadge(for: task, avatarSize: 34)
                // The avatar had NO action, which was harmless while a face only ever meant
                // someone else's task. In project mode your own task is a face too, so without
                // one the control you are told to tap does nothing (task 132d7b3f).
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(assignee.displayName))
        }
        // Nobody assigned: "U", not the checkbox (42013da7). Unassigned had been folded in
        // with "mine", so a task nobody owns looked exactly like a task you own. Tapping it
        // still completes the task — the mark changes, the action does not.
        else if leadingKind == .unassigned {
            Button(action: { handleLeadingTap() }) {
                Group {
                    if showsRepeatFrame {
                        // Repeating: the U sits inside the repeat arrows (AITD-602).
                        RepeatFramedMark(priority: task.priority) {
                            Text(TaskLeadingControl.unassignedGlyph)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(priorityColor)
                        }
                    } else {
                        Text(TaskLeadingControl.unassignedGlyph)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(priorityColor)
                            .frame(width: 34, height: 34)
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .stroke(priorityColor, lineWidth: 2))
                    }
                }
                .strikethrough(task.completed)
                .opacity(task.completed ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(NSLocalizedString("assignee.unassigned", comment: "")))
        } else {
            // Show completion checkbox for own tasks
            // Using custom checkbox images matching mobile web
            Button(action: { handleLeadingTap() }) {
                checkboxImage
            }
            .buttonStyle(.plain)
        }
    }

    /// Whether the face or U is drawn inside the repeat arrows (AITD-602). The shared rule decides.
    private var showsRepeatFrame: Bool {
        TaskLeadingControl.showsRepeatFrame(kind: leadingKind, repeating: task.repeating)
    }

    /// The assignee's photo, or their initials while it loads. Unsized and unclipped: the square
    /// and the repeat frame each give it their own shape.
    private func assigneePhoto(_ assignee: User, initialsSize: CGFloat) -> some View {
        // Use cachedImageURL to leverage UserImageCache from list member data
        CachedAsyncImage(url: assignee.cachedImageURL.flatMap { URL(string: $0) }) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: {
            // Show initials placeholder for loading or failed states
            InitialsAvatar(initials: assignee.initials, shape: Rectangle(), font: .system(size: initialsSize, weight: .semibold))
        }
        // Keyed on the person: CachedAsyncImage keeps its loaded image while its identity
        // holds, so without this a reassignment could keep the old face (AITD-442).
        .id(AssigneeResolver.avatarIdentity(for: assignee.id))
    }

    /// Get card background color (20% transparent white on Ocean theme for subtle cyan show-through)
    private func getCardBackground() -> Color {
        // The board card's fill too: `surface`, `surface-hover` when selected (ADEV-194).
        TaskCardFill.color(theme: effectiveTheme, isSelected: isSelected)
    }

    /// Get border color based on current theme
    private func getBorderColor() -> Color {
        if effectiveTheme == "ocean" {
            return Theme.Ocean.border  // Cyan border on Ocean
        }
        if effectiveTheme == "light" {
            return Theme.LiquidGlass.border  // Subtle glass edge on Light
        }
        return effectiveTheme == "dark" ? Theme.Dark.border : Theme.border
    }

    /// Get background color for list badges
    private func getBadgeBackground() -> Color {
        if effectiveTheme == "light" {
            return Color.white.opacity(0.3)  // Translucent badge on glass
        }
        if effectiveTheme == "ocean" {
            return Theme.Ocean.bgTertiary  // Subtle gray for badges on white cards
        }
        return effectiveTheme == "dark" ? Theme.Dark.bgSecondary : Theme.bgSecondary
    }
    
    private var priorityColor: Color {
        switch task.priority {
        case .none:
            return Theme.priorityNone
        case .low:
            return Theme.priorityLow
        case .medium:
            return Theme.priorityMedium
        case .high:
            return Theme.priorityHigh
        }
    }

    /// The shared checkbox art (ADEV-148), drawn from astrid-core's layers (ADEV-164).
    private var checkboxImage: some View {
        TaskCheckboxArt(priority: task.priority.rawValue, completed: task.completed,
                        repeating: TaskCheckboxAsset.isRepeating(task.repeating))
    }

    /// Format date + time in short form (e.g., "Jan 5 6:26 PM")
    /// Used when task has a specific time set (not all-day)
    /// Date+time uses local timezone (user's timezone) since it represents a specific moment
    private func formatDateTimeShort(_ date: Date) -> String {
        // Local timezone (nil): a timed date is a specific moment in the user's zone. Cached, not
        // built per row per redraw (AITD-455).
        let day = DateFormatterCache.formatter(.pattern("MMM d")).string(from: date)
        let time = DateFormatterCache.formatter(.styles(date: .none, time: .short)).string(from: date)  // e.g., "6:26 PM"
        return "\(day) \(time)"
    }


}


/// Arrow indicator that points from selected task row to task details pane
#Preview {
    let task = Task(
        id: "1",
        title: "Sample Task",
        description: "This is a sample task description",
        creatorId: "user1",
        isAllDay: false,
        repeating: .never,
        priority: .high,
        isPrivate: false,
        completed: false
    )

    List {
        TaskRowView(task: task) {
            AppLog.debug("Toggled")
        }
    }
}
