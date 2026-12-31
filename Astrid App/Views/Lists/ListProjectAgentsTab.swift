import SwiftUI

/// List Settings' Project & Agents tab (ADEV-529): the project and its board, the goals the list
/// serves, the AI coding agent and the agent policy. These sections used to sit in Admin; which
/// of them appear, and in what order, is astrid-core's `listSettings` answer (`sections`).
struct ListProjectAgentsTab: View {
    @ThemedPalette private var palette

    let list: TaskList
    /// Core's section ids for this tab, in order.
    let sections: [String]
    let onUpdate: (TaskList) -> Void

    // Project status board state
    @State private var showingDisableBoardConfirmation = false
    @State private var boardOperationInFlight = false
    @State private var boardError: String?

    // GitHub integration
    @State private var githubRepositoryId: String?
    @State private var availableRepositories: [GitHubRepository] = []
    @State private var loadingRepositories = false
    @State private var repositoriesError: String?

    // AI provider status (determines if GitHub integration should be shown)
    @State private var hasAIProviders = false

    @StateObject private var githubSync = GitHubSyncService.shared

    init(list: TaskList, sections: [String], onUpdate: @escaping (TaskList) -> Void) {
        self.list = list
        self.sections = sections
        self.onUpdate = onUpdate
        _githubRepositoryId = State(initialValue: list.githubRepositoryId)
    }

    var body: some View {
        Form {
            ForEach(sections, id: \.self) { section in
                switch section {
                case "project": projectSection
                case "boardColumns": boardColumnsSection
                case "boardRows": boardRowsSection
                case "goals": goalsSection
                case "aiAgent": aiAgentSection
                case "agentPolicy": agentPolicySection
                case "connectedServices": sourcesSection(section, kinds: [.metric],
                                                         titleKey: "list_settings.section.connected_services")
                case "ideas": sourcesSection(section, kinds: [.experiment, .estimator],
                                             titleKey: "list_settings.section.ideas")
                // A section this build cannot draw shows nothing.
                default: EmptyView()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.bgPrimary)
        .task {
            await loadAIProviderStatus()
            if hasAIProviders {
                await loadRepositories()
            }
            await githubSync.refreshStatus()
        }
        .alert("Disable board?", isPresented: $showingDisableBoardConfirmation) {
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { }
            Button("Disable", role: .destructive) {
                disableBoard()
            }
        } message: {
            Text(ProjectPeople.deletionDetail(
                "This removes the project and its status columns. The list keeps its tasks, but completed tasks stay completed and active tasks lose any status.",
                projectId: showingDisableBoardConfirmation ? list.projectId : nil))
        }
    }

    // MARK: - Sections

    /// Which project the list is in, and its board.
    private var projectSection: some View {
        Section {
            // Which project the list is in, and where it may move (AITD-682).
            ListProjectSettingsRow(list: list)
            if list.projectId != nil {
                Button(action: { ProjectPeople.askToDelete(projectId: list.projectId) { showingDisableBoardConfirmation = true } }) {
                    HStack {
                        Image(systemName: "rectangle.split.3x1")
                        Text("Disable Board")
                    }
                    .foregroundColor(palette.errorInk)
                }
                .disabled(boardOperationInFlight)
            } else {
                Button(action: createBoard) {
                    HStack {
                        Image(systemName: "rectangle.split.3x1")
                        Text(NSLocalizedString("list_settings.row.create_project", comment: ""))
                        if boardOperationInFlight {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(boardOperationInFlight)
            }
            if let boardError {
                Text(boardError)
                    .font(.footnote)
                    .foregroundStyle(palette.errorInk)
            }
        } header: {
            Text(NSLocalizedString("list_settings.section.project", comment: ""))
        } footer: {
            Text(list.projectId == nil
                 ? "Creates a project and seeds Ready / Doing / Waiting status columns. Inbox and Done are virtual."
                 : "Removes the project + its status columns. This list will detach but keep its tasks.")
                .font(.footnote)
        }
    }

    /// The board's columns (ADEV-540): add, rename, reorder and remove, as core's row offers.
    private var boardColumnsSection: some View {
        BoardColumnsEditor(list: list,
                           operations: ListSettingsLayout.operations(
                               for: list, canEditSettings: ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId),
                               section: "boardColumns")) { editor in
            Section(NSLocalizedString("list_settings.section.board_columns", comment: "")) { editor }
        }
    }

    /// The lists the project's board shows as rows (ADEV-541): add, reorder and remove.
    private var boardRowsSection: some View {
        BoardRowsEditor(list: list,
                        operations: ListSettingsLayout.operations(
                            for: list, canEditSettings: ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId),
                            section: "boardRows")) { editor in
            Section(NSLocalizedString("list_settings.section.board_rows", comment: "")) { editor }
        }
    }

    /// The goals every task on the list serves (ADEV-328; web GoalChips). Only in a project with
    /// goals, and only a list admin may change them (ListPermissions).
    @ViewBuilder
    private var goalsSection: some View {
        if ListProjectControl.isOffered, let projectId = list.projectId {
            GoalChipsView(subject: .list(list.id), projectId: projectId,
                          canEdit: ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId)) { chips in
                Section(NSLocalizedString("list_settings.section.goals", comment: "")) { chips }
            }
        }
    }

    /// Connected services and How ideas are judged (ADEV-542): the project's outside sources,
    /// connected, tested and removed in place. Only in a project; nothing when the feature is off.
    @ViewBuilder
    private func sourcesSection(_ section: String, kinds: [ProjectSources.Kind], titleKey: String) -> some View {
        if let projectId = list.projectId {
            ProjectSourcesEditor(projectId: projectId, kinds: kinds,
                                 operations: ProjectSources.operations(for: list, section: section)) { editor in
                Section(NSLocalizedString(titleKey, comment: "")) { editor }
            }
        }
    }

    /// The agent policy (ADEV-333): who takes unassigned Ready work, what an agent may do alone,
    /// who it asks. The editor saves itself; the server's `canEdit` decides the rest.
    private var agentPolicySection: some View {
        Section(NSLocalizedString("list_settings.section.agent_policy", comment: "")) {
            NavigationLink {
                OrchestrationPolicyEditor(list: list)
            } label: {
                Label(NSLocalizedString("orchestrationPolicy.title", comment: ""), systemImage: "checkmark.shield")
            }
            .accessibilityIdentifier("listSettings.agentPolicy")
        }
    }

    /// The AI coding agent's repository — only when the user has AI providers configured.
    @ViewBuilder
    private var aiAgentSection: some View {
        if hasAIProviders {
            Section {
                VStack(alignment: .leading, spacing: Theme.spacing8) {
                    Text(NSLocalizedString("lists.link_repo_description", comment: ""))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)

                    if loadingRepositories {
                        HStack {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text(NSLocalizedString("lists.loading_repositories", comment: ""))
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.textMuted)
                        }
                    } else if let error = repositoriesError {
                        VStack(alignment: .leading, spacing: Theme.spacing4) {
                            Text(error)
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.errorInk)
                            Button(NSLocalizedString("actions.retry", comment: "")) {
                                _Concurrency.Task {
                                    await loadRepositories()
                                }
                            }
                            .font(Theme.Typography.caption1())
                        }
                    } else {
                        Picker(NSLocalizedString("lists.github_repository", comment: ""), selection: $githubRepositoryId) {
                            Text(NSLocalizedString("lists.none", comment: "")).tag(nil as String?)

                            if !availableRepositories.isEmpty {
                                Divider()
                                ForEach(availableRepositories) { repo in
                                    Text(repo.name).tag(repo.fullName as String?)
                                }
                            }
                        }
                        .onChange(of: githubRepositoryId) { _, _ in
                            saveGitHubSettings()
                        }

                        // One tap: reuse the issues-sync repo when the coding
                        // agent's installation can also reach it.
                        if githubRepositoryId == nil,
                           let syncLink = githubSync.links.first(where: { $0.astridListId == list.id }),
                           availableRepositories.contains(where: { $0.fullName == syncLink.remoteContainerId }) {
                            Button {
                                githubRepositoryId = syncLink.remoteContainerId
                                saveGitHubSettings()
                            } label: {
                                Label(String(format: NSLocalizedString("sync.use_repo", comment: "Use repo X"), syncLink.remoteContainerId),
                                      systemImage: "link")
                                    .font(Theme.Typography.caption1())
                            }
                        }

                        if availableRepositories.isEmpty {
                            Text(NSLocalizedString("lists.no_repositories_found", comment: ""))
                                .font(Theme.Typography.caption2())
                                .foregroundColor(palette.textMuted)
                        }

                        Button {
                            _Concurrency.Task {
                                await loadRepositories(refresh: true)
                            }
                        } label: {
                            HStack {
                                Image(systemName: "arrow.clockwise")
                                Text(NSLocalizedString("userMenu.refreshData", comment: ""))
                            }
                            .font(Theme.Typography.caption1())
                        }
                        .disabled(loadingRepositories)
                    }
                }
                .padding(.vertical, Theme.spacing8)
            } header: {
                Text(NSLocalizedString("list_settings.section.ai_agent", comment: ""))
            }
        }
    }

    // MARK: - AI agent

    private func loadAIProviderStatus() async {
        do {
            let status = try await RemoteResourceService.shared.getGitHubStatus()
            hasAIProviders = !status.aiProviders.isEmpty || status.hasAIKeys
        } catch {
            AppLog.debug("❌ [ListProjectAgentsTab] Failed to load AI provider status: \(error)")
            hasAIProviders = false
        }
    }

    private func loadRepositories(refresh: Bool = false) async {
        loadingRepositories = true
        repositoriesError = nil

        do {
            let response = try await RemoteResourceService.shared.getGitHubRepositories(refresh: refresh)
            availableRepositories = response.repositories
        } catch {
            AppLog.debug("❌ [ListProjectAgentsTab] Failed to load repositories: \(error)")
            repositoriesError = "Failed to load repositories. Please check your GitHub connection."
        }

        loadingRepositories = false
    }

    private func saveGitHubSettings() {
        var updated = list
        updated.githubRepositoryId = githubRepositoryId
        onUpdate(updated)
    }

    // MARK: - Project board

    private func createBoard() {
        boardOperationInFlight = true
        boardError = nil
        _Concurrency.Task {
            do {
                // Create the project AND attach this list to it as the
                // regular (domain) list. Without the second step the
                // board's Inbox column stays empty because
                // the core's board finds no list with the projectId.
                _ = try await ProjectService.shared.createBoardForList(list)
                await MainActor.run {
                    boardOperationInFlight = false
                    // createBoardForList set the list's projectId in
                    // ListService; push the fresh list up so this tab
                    // re-renders and the button flips to "Disable Board".
                    if let fresh = ListService.shared.lists.first(where: { $0.id == list.id }) {
                        onUpdate(fresh)
                    }
                }
            } catch {
                await MainActor.run {
                    boardOperationInFlight = false
                    boardError = "Couldn't create board: \(error.localizedDescription)"
                }
            }
        }
    }

    private func disableBoard() {
        guard let projectId = list.projectId else { return }
        boardOperationInFlight = true
        boardError = nil
        _Concurrency.Task {
            do {
                _ = try await ProjectService.shared.deleteProject(id: projectId)
                await MainActor.run {
                    boardOperationInFlight = false
                    // deleteProject detached the list in ListService;
                    // push the fresh (projectId-cleared) list up so the
                    // button flips back to "Create Board".
                    if let fresh = ListService.shared.lists.first(where: { $0.id == list.id }) {
                        onUpdate(fresh)
                    }
                }
            } catch {
                await MainActor.run {
                    boardOperationInFlight = false
                    boardError = "Couldn't disable board: \(error.localizedDescription)"
                }
            }
        }
    }
}
