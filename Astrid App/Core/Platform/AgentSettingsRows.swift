//  AgentSettingsRows.swift
//  The AI agent section: which model answers, and the repository its coding agents work in (ADEV-1685).
//  One pair of rows for a list and a project, on iPhone, iPad and Mac. The Mac had only the model
//  (AITD-380) and iPhone only the repository.
//
//  Both are kept on a list. A project has none of its own, so choosing in project settings sets every
//  list in it, and says so; where its lists differ, the row says that until one is chosen.

import SwiftUI

/// One setting read across lists: what they share, or that they differ.
struct SharedListSetting: Equatable {
    let value: String?
    let differs: Bool

    init(_ values: [String?]) {
        let first = values.first ?? nil
        differs = values.contains { $0 != first }
        value = differs ? nil : first
    }
}

struct AgentSettingsRows: View {
    let subject: SettingsSubject
    /// A list as it is after a change, for a screen that keeps its own copy.
    var onSaved: (TaskList) -> Void = { _ in }

    @ObservedObject private var listService = ListService.shared
    @ObservedObject private var githubSync = GitHubSyncService.shared
    @State private var agents: [AvailableAgent] = []
    @State private var started = false
    @State private var isLoading = true
    @State private var repositories: [GitHubRepository] = []
    /// Once it is known there is an agent that could use a repository.
    @State private var offersRepository = false
    @State private var loadingRepositories = false
    @State private var repositoriesFailed = false
    @State private var isSaving = false
    @State private var saveFailed = false
    @ThemedPalette private var palette

    /// The tag of a row whose lists differ. No agent or repository is called this.
    private static let mixed = "\u{1}mixed"

    private var isProject: Bool { subject.settingsFor == .project }

    var body: some View {
        Group {
            if isLoading {
                ProgressView().controlSize(.small)
            } else if choices.isEmpty {
                // Server-run, so it needs a keyed agent. Nothing to choose between is said, not drawn
                // as an empty picker.
                caption(String(format: NSLocalizedString("settings.agents.model.empty", comment: ""),
                               Brand.appName, Brand.appName))
            } else {
                modelPicker
                if !isProject {
                    caption(String(format: NSLocalizedString("lists.ai_agent.footer", comment: ""), Brand.appName))
                }
            }
            if offersRepository { repositoryRows }
            if isProject, !choices.isEmpty || offersRepository {
                caption(NSLocalizedString("project_agents.every_list", comment: ""))
            }
            if saveFailed {
                Text(NSLocalizedString("mac.failed.save", comment: ""))
                    .font(Theme.Typography.caption1()).foregroundStyle(palette.errorInk)
            }
        }
        .disabled(isSaving || subject.lists.isEmpty)
        // A `Group` hands its modifiers to each row it holds, and a `.task` ends with its row. So this
        // starts once, on whichever row comes first, and outlives it.
        .onAppear {
            guard !started else { return }
            started = true
            _Concurrency.Task { await load() }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(Theme.Typography.caption1()).foregroundStyle(palette.textMuted)
    }

    // MARK: - Model

    /// The default assistant is what "account default" already means, so it is not a choice.
    private var choices: [AvailableAgent] { AvailableAgent.modelOptions(agents) }

    private var modelPicker: some View {
        picker(titleKey: "list_settings.row.model",
               setting: SharedListSetting(subject.lists.map { ListAgentSettings.currentDefaultAgentId(on: $0) }),
               save: setModel) {
            Text(NSLocalizedString("lists.ai_agent.account_default", comment: "")).tag("")
            ForEach(choices) { Text("\($0.name) · \($0.serviceDisplayName)").tag($0.id) }
        }
        .accessibilityIdentifier("listEdit.aiAgent")
    }

    /// Through the service, which carries the list's enabled types forward: `aiAgentConfig` REPLACES
    /// the stored config, so a naive write erases them.
    private func setModel(_ agentId: String?) -> (String) async throws -> TaskList {
        { try await ListService.shared.setListDefaultAgent(listId: $0, agentId: agentId) }
    }

    // MARK: - Repository

    private var repository: SharedListSetting { SharedListSetting(subject.lists.map(\.githubRepositoryId)) }

    private func setRepository(_ name: String?) -> (String) async throws -> TaskList {
        { try await ListService.shared.updateListAdvanced(listId: $0, updates: ["githubRepositoryId": name ?? NSNull()]) }
    }

    @ViewBuilder private var repositoryRows: some View {
        if repositoriesFailed {
            Text(NSLocalizedString("lists.no_repositories_found", comment: ""))
                .font(Theme.Typography.caption1()).foregroundStyle(palette.errorInk)
            Button(NSLocalizedString("actions.retry", comment: "")) { refreshRepositories() }
        } else {
            picker(titleKey: "list_settings.row.repository", setting: repository, save: setRepository) {
                Text(NSLocalizedString("lists.none", comment: "")).tag("")
                // The one chosen stays in the list when this account cannot see it.
                if let chosen = repository.value, !repositories.contains(where: { $0.fullName == chosen }) {
                    Text(verbatim: chosen).tag(chosen)
                }
                ForEach(repositories) { Text(verbatim: $0.name).tag($0.fullName) }
            }
            .accessibilityIdentifier("listSettings.repository")
            caption(NSLocalizedString("lists.link_repo_description", comment: ""))
            // One tap: the repository the issues sync already uses, when the coding agent can reach it.
            if let synced = syncedRepository {
                Button {
                    save(setRepository(synced))
                } label: {
                    Label(String(format: NSLocalizedString("sync.use_repo", comment: ""), synced), systemImage: "link")
                }
            }
            Button { refreshRepositories() } label: {
                Label(NSLocalizedString("userMenu.refreshData", comment: ""), systemImage: "arrow.clockwise")
            }
            .disabled(loadingRepositories)
        }
    }

    private var syncedRepository: String? {
        guard repository.value == nil, !repository.differs else { return nil }
        let ids = Set(subject.lists.map(\.id))
        return githubSync.links.first { link in
            ids.contains(link.astridListId) && repositories.contains { $0.fullName == link.remoteContainerId }
        }?.remoteContainerId
    }

    // MARK: - Choosing

    private func picker<Options: View>(titleKey: String, setting: SharedListSetting,
                                       save write: @escaping (String?) -> (String) async throws -> TaskList,
                                       @ViewBuilder options: () -> Options) -> some View {
        Picker(NSLocalizedString(titleKey, comment: ""), selection: Binding(
            get: { setting.differs ? Self.mixed : setting.value ?? "" },
            set: { choice in
                guard choice != Self.mixed, setting.differs || choice != setting.value ?? "" else { return }
                save(write(choice.isEmpty ? nil : choice))
            })) {
            if setting.differs {
                Text(NSLocalizedString("project_agents.lists_differ", comment: "")).tag(Self.mixed)
            }
            options()
        }
    }

    /// Every list it covers, each through the service. One refused does not stop the rest.
    private func save(_ write: @escaping (String) async throws -> TaskList) {
        guard !isSaving else { return }
        isSaving = true
        saveFailed = false
        let ids = subject.lists.map(\.id)
        _Concurrency.Task {
            for id in ids {
                do { onSaved(try await write(id)) } catch { saveFailed = true }
            }
            isSaving = false
        }
    }

    // MARK: - Reading

    private func load() async {
        agents = (try? await ChatService.shared.fetchServerRunAgents()) ?? []
        isLoading = false
        guard let status = try? await RemoteResourceService.shared.getGitHubStatus(),
              !status.aiProviders.isEmpty || status.hasAIKeys else { return }
        offersRepository = true
        await loadRepositories(refresh: false)
        await githubSync.refreshStatus()
    }

    private func refreshRepositories() {
        _Concurrency.Task { await loadRepositories(refresh: true) }
    }

    private func loadRepositories(refresh: Bool) async {
        loadingRepositories = true
        defer { loadingRepositories = false }
        do {
            repositories = try await RemoteResourceService.shared.getGitHubRepositories(refresh: refresh).repositories
            repositoriesFailed = false
        } catch {
            repositoriesFailed = true
        }
    }
}
