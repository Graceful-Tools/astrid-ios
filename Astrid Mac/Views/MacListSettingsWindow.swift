//  MacListSettingsWindow.swift
//  Astrid for Mac — one List Settings window, in tabs (AITD-388).
//
//  WHY TABS, AND WHY THESE. iOS (`ListSettingsModal`) and Web (`list-settings-popover.tsx`) have
//  had one modal with Sort & Filters / Membership / Admin for a long time. Mac scattered the same
//  material across three unrelated entry points — a filter sheet on the toolbar, "Sharing" in the
//  list menu, "Edit" in the same menu — so there was no single place that answered "what is true
//  about this list", and no visible line between the settings that are yours and the settings
//  that are everyone's.
//
//  THAT LINE IS THE POINT, and it is drawn honestly. Sort & Filters LOOKS like a personal view
//  and is not one: sort, the six filters, "saved filter" and "show subtasks" are all columns on
//  the shared list row, on every platform, so changing one changes it for every member. The tab
//  says so rather than implying a private view that does not exist. Making them genuinely
//  per-user is a backend change and is filed separately; until then the honest thing is to label
//  what is actually happening.

#if os(macOS)
import SwiftUI
import AppKit

struct MacListSettingsWindow: View {
    let list: TaskList
    /// Deleting the list, from the Admin tab (AITD-552). The opener owns it — it clears the
    /// selection that pointed at the list — so the window only closes itself and hands it over.
    var onDelete: (TaskList) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @StateObject private var listService = ListService.shared
    @State private var tab: Tab

    enum Tab: Hashable {
        case sortFilters, membership, insights, admin, projectAgents

        /// The tab core's `listSettings` id names (ADEV-529), or nil for one this build cannot draw.
        init?(coreId: String) {
            switch coreId {
            case ListSettingsLayout.TabId.filters: self = .sortFilters
            case ListSettingsLayout.TabId.membership: self = .membership
            case ListSettingsLayout.TabId.insights: self = .insights
            case ListSettingsLayout.TabId.admin: self = .admin
            case ListSettingsLayout.TabId.projectAgents: self = .projectAgents
            default: return nil
            }
        }
    }

    /// Settings that were quick actions in the gear's menu until the gear opened this window
    /// directly (AITD-553).
    enum Setting { case favorite, board }

    /// Where each one lives. Favourite is yours alone, so it sits with the other personal view
    /// settings; a board changes the list for everyone, and lives with the project on the
    /// Project & Agents tab — as on iOS (ADEV-529).
    static func tab(for setting: Setting) -> Tab {
        switch setting {
        case .favorite: return .sortFilters
        case .board: return .projectAgents
        }
    }

    /// Core's tabs for `list` (ADEV-529), in its order, each with what to call it.
    static func tabs(for list: TaskList, canEditSettings: Bool) -> [(tab: Tab, layout: ListSettingsLayout.Tab)] {
        ListSettingsLayout.tabs(for: list, canEditSettings: canEditSettings).compactMap { layout in
            Tab(coreId: layout.id).map { ($0, layout) }
        }
    }

    /// Sized to the screen (AITD-553): wider where there is room, and tall enough that the
    /// Filters tab shows every row without scrolling. The content must still FIT whatever this
    /// is — what does not fit is centred, so the title came off the top and Done off the bottom
    /// (AITD-483) — which is why the tabs' own content scrolls inside it, not the window.
    static var size: CGSize {
        MacListChrome.settingsPopoverSize(screen: NSScreen.main?.visibleFrame.size
                                          ?? CGSize(width: 1440, height: 900))
    }

    init(list: TaskList, initialTab: Tab = .sortFilters, onDelete: @escaping (TaskList) -> Void = { _ in }) {
        self.list = list
        self.onDelete = onDelete
        _tab = State(initialValue: initialTab)
    }

    private var currentList: TaskList {
        listService.lists.first { $0.id == list.id } ?? list
    }

    /// Admin is offered only to those who can use it — the same rule the menu and Web use, asked
    /// of `ListPermissions` rather than restated.
    private var canEditSettings: Bool {
        ListPermissions.canEditSettings(currentList, userId: AuthManager.shared.userId)
    }

    var body: some View {
        content
            .frame(width: Self.size.width, height: Self.size.height)
            .background(Theme.bgPrimary)
            .onChange(of: canEditSettings) {
                // A demotion while the window is open must not strand you on a tab you may no
                // longer use — the same correction iOS makes.
                if !canEditSettings, tab == .admin || tab == .projectAgents { tab = .sortFilters }
            }
    }

    /// Everything inside the window's frame. The title, the tabs and Done take what they need
    /// and the tab's own content takes the rest, scrolling inside it — never the reverse.
    var content: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            // The shared settings header (ADEV-395, `MacSettingsPage`): Project Settings opens
            // with the same one, so the two read as one design.
            MacSettingsHeader(systemImage: "list.bullet.rectangle",
                              title: String(format: NSLocalizedString("mac.list_settings_title", comment: ""),
                                            currentList.name))

            // Core's tabs and order (ADEV-529): Filters · Members · Insights (not on a saved
            // filter) · Admin · Project & Agents, the last two for editors only.
            // A strip that shares the width, not a segmented control: that one would not shrink
            // below its labels and pushed the window's content off both sides (ADEV-605).
            MacSettingsTabStrip(tabs: Self.tabs(for: currentList, canEditSettings: canEditSettings).map {
                ($0.tab, NSLocalizedString($0.layout.titleKey ?? "", comment: ""))
            }, selection: $tab)
            .accessibilityIdentifier("listSettings.tabs")

            Group {
                switch tab {
                case .sortFilters:
                    // Scrolls only on a screen too short for the popover's full height; anywhere
                    // it fits, the grid shows every filter at once (AITD-553). Settings cards in
                    // the readable column (ADEV-398).
                    MacSettingsColumn(padding: 0) {
                        MacSettingsCard(systemImage: "eye", title: NSLocalizedString("mac.view", comment: "")) {
                            Toggle(NSLocalizedString("lists.favorite", comment: ""), isOn: Binding(
                                get: { currentList.isFavorite ?? false },
                                set: { isOn in
                                    AppActions.perform("Update favourite") {
                                        _ = try await listService.toggleFavorite(listId: currentList.id,
                                                                                 isFavorite: isOn)
                                    }
                                }))
                                .accessibilityIdentifier("listSettings.favorite")
                        }
                        // The note is said out loud, because a window called List Settings
                        // suggests otherwise: since AITD-394 these are the VIEWER's, stored
                        // per-user on the server, so changing them disturbs nobody else. The
                        // exception the copy names is manualSortOrder — choosing manual sort is
                        // yours, the arrangement it orders by is everyone's.
                        MacSettingsCard(systemImage: "line.3.horizontal.decrease.circle",
                                        title: NSLocalizedString("lists.sort_and_filters", comment: ""),
                                        description: NSLocalizedString("lists.sort_filters_personal_note", comment: "")) {
                            MacListSortFiltersContent(list: currentList)
                        }
                    }
                case .membership:
                    MacListMembershipTab(list: currentList)
                case .insights:
                    MacSettingsColumn(padding: 0) {
                        ListInsightsView(listId: currentList.id)
                    }
                case .admin:
                    MacListAdminTab(list: currentList) {
                        dismiss()
                        onDelete(currentList)
                    }
                case .projectAgents:
                    MacListProjectAgentsTab(list: currentList)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                Spacer()
                Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return)
            }
        }
        .padding(Theme.spacing20)
    }
}

/// The all-users settings: everything that changes the list itself.
///
/// A thin host over the existing editor rather than a second copy of it (ASTRID.md rule 8).
/// `MacListEditSheet` already owns name, description, colour, image, task defaults, the
/// recently-completed window and the per-list AI model, and it is still the sheet that CREATES a
/// list — so it is embedded here with its own chrome suppressed instead of being reimplemented.
///
/// It also holds Delete (AITD-552), which used to be a quick action in the list's gear menu and
/// sidebar right-click. Destroying a list belongs with the settings that change it for everyone,
/// behind a confirmation — iOS's `ListAdminTab` has kept it in a Danger Zone all along.
struct MacListAdminTab: View {
    let list: TaskList
    var onDelete: () -> Void = {}
    @State private var confirmingDelete = false

    /// Owner only: an admin may change every setting but not destroy other people's work. The
    /// rule is `ListPermissions`', never restated (PRODUCT_CONTRACT.md).
    static func offersDelete(for list: TaskList, userId: String?) -> Bool {
        ListPermissions.canDelete(list, userId: userId)
    }

    /// Enable / Disable Board (AITD-553), which was in the gear's menu and the board's own ⋯
    /// strip. Anyone who may edit the list's settings — the rule the menu used.
    static func offersBoardSwitch(for list: TaskList, userId: String?) -> Bool {
        ListPermissions.canEditSettings(list, userId: userId)
    }

    /// The Project card shows when it has something in it: the project row, the goals or the
    /// board switch. An empty titled card is worse than none.
    static func showsProjectCard(projectRow: Bool, goals: Bool, boardSwitch: Bool) -> Bool {
        projectRow || goals || boardSwitch
    }

    /// The label names what the click will DO.
    static func boardSwitchLabelKey(hasBoard: Bool) -> String {
        hasBoard ? "mac.disable_board" : "mac.enable_board"
    }

    var body: some View {
        // Scrolls: a list with an image and task defaults is taller than the window, and a plain
        // stack pushed the window's title and Done out of it (AITD-483). Settings cards in the
        // readable column (ADEV-398).
        MacSettingsColumn(padding: 0) {
            // The editor brings its own cards when embedded: Details, Image, New-task defaults and
            // Recently completed. The project, board, goals, AI agent and agent policy are on the
            // Project & Agents tab (ADEV-529, core's `listSettings`).
            MacListEditSheet(existing: list, embedded: true, showsAI: false)
            if Self.offersDelete(for: list, userId: AuthManager.shared.userId) {
                dangerZone
            }
        }
        .confirmationDialog(NSLocalizedString("mac.delete_list_confirm", comment: ""),
                            isPresented: $confirmingDelete) {
            Button(String(format: NSLocalizedString("mac.delete_list_named", comment: ""), list.name),
                   role: .destructive, action: onDelete)
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("lists.delete_confirm", comment: ""))
        }
    }

    private var dangerZone: some View {
        MacSettingsCard(systemImage: "exclamationmark.triangle",
                        title: NSLocalizedString("messages.danger_zone", comment: ""), tone: .danger) {
            Button(role: .destructive) { confirmingDelete = true } label: {
                Label(NSLocalizedString("lists.delete_list", comment: ""), systemImage: "trash")
            }
            .accessibilityIdentifier("listSettings.deleteList")
        }
    }
}

/// List Settings' Project & Agents tab (ADEV-529): the project and its board, the goals the list
/// serves, the AI agent and the agent policy — out of Admin, in the order core's `listSettings`
/// gives, board columns (ADEV-540) and board rows (ADEV-541) included. Connecting a service is a
/// follow-up.
struct MacListProjectAgentsTab: View {
    let list: TaskList
    @State private var showingAgentPolicy = false
    @State private var boardBusy = false
    @State private var confirmingDisable = false
    /// Observed so the Project card appears once projects load (`MacListProjectRow.shows`).
    @ObservedObject private var projectService = ProjectService.shared

    private var sections: [String] {
        let canEdit = ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId)
        return ListSettingsLayout.tabs(for: list, canEditSettings: canEdit)
            .first { $0.id == ListSettingsLayout.TabId.projectAgents }?.sectionIds ?? []
    }

    var body: some View {
        MacSettingsColumn(padding: 0) {
            ForEach(sections, id: \.self) { section in
                switch section {
                case "project": projectCard
                case "boardColumns": boardColumnsCard
                case "boardRows": boardRowsCard
                case "goals": goalsCard
                case "aiAgent": aiCard
                case "agentPolicy": policyCard
                case "connectedServices": sourcesCard(section, kinds: [.metric], systemImage: "link",
                                                      titleKey: "list_settings.section.connected_services")
                case "ideas": sourcesCard(section, kinds: [.experiment, .estimator], systemImage: "lightbulb",
                                          titleKey: "list_settings.section.ideas")
                default: EmptyView()
                }
            }
        }
        .sheet(isPresented: $showingAgentPolicy) {
            OrchestrationPolicyEditor(list: list)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(NSLocalizedString("actions.done", comment: "")) { showingAgentPolicy = false }
                            .keyboardShortcut(.return)
                    }
                }
                .frame(minWidth: MacLayout.formSheetMinWidth, minHeight: MacLayout.formSheetMinHeight)
        }
    }

    /// Which project the list is in and its board. Shown when it has something in it.
    @ViewBuilder
    private var projectCard: some View {
        let boardSwitch = MacListAdminTab.offersBoardSwitch(for: list, userId: AuthManager.shared.userId)
        if MacListAdminTab.showsProjectCard(projectRow: MacListProjectRow.shows(list: list),
                                            goals: false, boardSwitch: boardSwitch) {
            MacSettingsCard(systemImage: "rectangle.3.group",
                            title: NSLocalizedString("list_settings.section.project", comment: "")) {
                // Which project the list is in, and moving it (AITD-681). Draws nothing when
                // Project Mode is off or the core offers no move.
                MacListProjectRow(list: list)
                if boardSwitch { boardSwitchControl }
            }
        }
    }

    /// The board's columns (ADEV-540), the editor iOS draws, in a card.
    private var boardColumnsCard: some View {
        BoardColumnsEditor(list: list,
                           operations: ListSettingsLayout.operations(
                               for: list, canEditSettings: ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId),
                               section: "boardColumns")) { editor in
            MacSettingsCard(systemImage: "rectangle.split.3x1",
                            title: NSLocalizedString("list_settings.section.board_columns", comment: "")) {
                editor
            }
        }
    }

    /// The lists the project's board shows as rows (ADEV-541), the editor iOS draws, in a card.
    private var boardRowsCard: some View {
        BoardRowsEditor(list: list,
                        operations: ListSettingsLayout.operations(
                            for: list, canEditSettings: ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId),
                            section: "boardRows")) { editor in
            MacSettingsCard(systemImage: "rectangle.split.1x2",
                            title: NSLocalizedString("list_settings.section.board_rows", comment: "")) {
                editor
            }
        }
    }

    /// Connected services and How ideas are judged (ADEV-542), the editor iOS draws, in a card.
    @ViewBuilder
    private func sourcesCard(_ section: String, kinds: [ProjectSources.Kind], systemImage: String,
                             titleKey: String) -> some View {
        if let projectId = list.projectId {
            ProjectSourcesEditor(projectId: projectId, kinds: kinds,
                                 operations: ProjectSources.operations(for: list, section: section)) { editor in
                MacSettingsCard(systemImage: systemImage, title: NSLocalizedString(titleKey, comment: "")) {
                    editor
                }
            }
        }
    }

    /// The goals every task on the list serves (ADEV-328), a list admin's to change.
    @ViewBuilder
    private var goalsCard: some View {
        if ListProjectControl.isOffered, let projectId = list.projectId {
            GoalChipsView(subject: .list(list.id), projectId: projectId,
                          canEdit: ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId)) { chips in
                MacSettingsCard(systemImage: "target",
                                title: NSLocalizedString("list_settings.section.goals", comment: "")) {
                    chips
                }
            }
        }
    }

    /// Which AI model answers in this list (AITD-380); it saves itself.
    private var aiCard: some View {
        MacSettingsCard(systemImage: "sparkles", title: NSLocalizedString("list_settings.section.ai_agent", comment: "")) {
            MacListAgentSection(list: list, showsHeading: false)
        }
    }

    /// The agent policy (ADEV-333), in its own sheet: a long form that saves each choice itself.
    private var policyCard: some View {
        MacSettingsCard(systemImage: "checkmark.shield",
                        title: NSLocalizedString("list_settings.section.agent_policy", comment: "")) {
            Button {
                showingAgentPolicy = true
            } label: {
                Label(NSLocalizedString("orchestrationPolicy.open", comment: ""), systemImage: "checkmark.shield")
            }
            .accessibilityIdentifier("listSettings.agentPolicy")
        }
    }

    private var boardSwitchControl: some View {
        let hasBoard = MacBoardControl.isEnabled(projectId: list.projectId)
        return HStack {
            Button(role: hasBoard ? .destructive : nil) {
                guard hasBoard else { return toggleBoard(hasBoard: false) }
                ProjectPeople.askToDelete(projectId: list.projectId) { confirmingDisable = true }
            } label: {
                Label(NSLocalizedString(MacListAdminTab.boardSwitchLabelKey(hasBoard: hasBoard), comment: ""),
                      systemImage: "square.grid.2x2")
            }
            .disabled(boardBusy)
            .help(hasBoard ? "" : NSLocalizedString("mac.board_create_columns_hint", comment: ""))
            .accessibilityIdentifier("listSettings.boardSwitch")
            // Disabling deletes the project, which can take its lists from people (ADEV-1583; iOS
            // has always asked).
            .confirmationDialog(NSLocalizedString("mac.disable_board", comment: ""), isPresented: $confirmingDisable) {
                Button(NSLocalizedString("mac.disable_board", comment: ""), role: .destructive) {
                    toggleBoard(hasBoard: true)
                }
                Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
            } message: {
                Text(ProjectPeople.deletionDetail(NSLocalizedString("projects.delete_confirm_detail", comment: ""),
                                                  projectId: confirmingDisable ? list.projectId : nil))
            }
            if boardBusy { ProgressView().controlSize(.small) }
        }
    }

    private func toggleBoard(hasBoard: Bool) {
        boardBusy = true
        let list = list
        AppActions.perform(hasBoard ? "Disable board" : "Enable board") {
            defer { boardBusy = false }
            if hasBoard {
                guard let projectId = list.projectId else { return }
                _ = try await ProjectService.shared.deleteProject(id: projectId)
            } else {
                _ = try await ProjectService.shared.createBoardForList(list)
            }
            _ = try? await ListService.shared.fetchLists()
        }
    }
}
#endif
