import SwiftUI

/// Admin settings tab for list settings
struct ListAdminTab: View {
    private static let newGoogleTasklistSelection = "__new_google_tasklist__"

    @ThemedPalette private var palette

    let list: TaskList
    let onUpdate: (TaskList) -> Void
    let onDelete: () -> Void

    @State private var listName: String
    @State private var listDescription: String
    @State private var showingDeleteConfirmation = false
    @State private var showingImagePicker = false
    @State private var currentImageUrl: String?

    // Recently completed window state
    @State private var recentlyCompletedPresetId: RecentlyCompletedPresetId
    @State private var recentlyCompletedSpecificDate: Date

    // Default task settings
    @State private var defaultAssigneeId: String?
    @State private var defaultPriority: Task.Priority
    @State private var defaultDueDate: String
    @State private var defaultDueTime: String?
    @State private var defaultRepeating: String

    // External sync (GitHub Issues / Google Tasks mirroring for THIS list)
    @StateObject private var githubSync = GitHubSyncService.shared
    @StateObject private var googleSync = GoogleTasksSyncService.shared
    @StateObject private var featureFlags = FeatureFlagService.shared
    @State private var syncRepos: [GitHubRepoDTO] = []
    @State private var syncTasklists: [GoogleTasklistDTO] = []
    @State private var selectedSyncRepo: String?
    @State private var selectedSyncTasklist: String?

    @ObservedObject private var memberService = ListMemberService.shared

    init(list: TaskList, onUpdate: @escaping (TaskList) -> Void, onDelete: @escaping () -> Void) {
        self.list = list
        self.onUpdate = onUpdate
        self.onDelete = onDelete

        _listName = State(initialValue: list.name)
        _listDescription = State(initialValue: list.description ?? "")
        _currentImageUrl = State(initialValue: list.imageUrl)
        _defaultAssigneeId = State(initialValue: list.defaultAssigneeId)
        _defaultPriority = State(initialValue: Task.Priority(rawValue: list.defaultPriority ?? 0) ?? .none)
        _defaultDueDate = State(initialValue: list.defaultDueDate ?? "none")
        _defaultDueTime = State(initialValue: list.defaultDueTime)
        _defaultRepeating = State(initialValue: list.defaultRepeating ?? "never")

        // Initialize Recently-completed picker from the list's stored window.
        let presetId = findPresetForWindow(list.recentlyCompletedWindow)?.id ?? .default24h
        _recentlyCompletedPresetId = State(initialValue: presetId)

        var initialDate = Date()
        if case let .sinceDate(dateString) = list.recentlyCompletedWindow {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            initialDate = formatter.date(from: dateString) ?? Date()
        }
        _recentlyCompletedSpecificDate = State(initialValue: initialDate)
    }

    // Computed property to create a list with the current image URL for live preview
    private var listWithCurrentImage: TaskList {
        var updated = list
        updated.imageUrl = currentImageUrl
        return updated
    }

    var body: some View {
        Form(content: {
            // List Info
            Section(NSLocalizedString("lists.list_information", comment: "")) {
                TextField(NSLocalizedString("lists.list_name", comment: ""), text: $listName)
                    .onChange(of: listName) { _, _ in
                        saveBasicInfo()
                    }

                TextField(NSLocalizedString("tasks.description", comment: ""), text: $listDescription, axis: .vertical)
                    .onChange(of: listDescription) { _, _ in
                        saveBasicInfo()
                    }
            }

            // List Appearance: the image, and the colour that marks the list where there is no
            // image (AITD-500).
            Section(NSLocalizedString("lists.list_appearance", comment: "")) {
                HStack(spacing: Theme.spacing16) {
                    // Current list image preview (with live update)
                    ListImageViewLarge(list: listWithCurrentImage, size: 64)
                        .id(currentImageUrl ?? "default") // Force view refresh when image changes

                    VStack(alignment: .leading, spacing: Theme.spacing4) {
                        Text(NSLocalizedString("lists.list_image", comment: ""))
                            .font(Theme.Typography.body())
                            .foregroundColor(palette.textPrimary)

                        Text(NSLocalizedString("lists.list_image_description", comment: ""))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(palette.textSecondary)
                    }

                    Spacer()

                    Button {
                        showingImagePicker = true
                    } label: {
                        Text(NSLocalizedString("actions.change", comment: ""))
                            .font(Theme.Typography.body())
                            .foregroundColor(Theme.accent)
                    }
                }
                .padding(.vertical, Theme.spacing8)

                VStack(alignment: .leading, spacing: Theme.spacing8) {
                    Text(NSLocalizedString("lists.list_color", comment: ""))
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textPrimary)

                    ListColorSwatches(color: list.displayColor, onPick: saveColor)
                }
                .padding(.vertical, Theme.spacing4)
            }

            // Default Task Settings
            Section(NSLocalizedString("lists.default_task_settings", comment: "")) {
                // Priority
                HStack {
                    Text(NSLocalizedString("tasks.priority", comment: ""))
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textPrimary)

                    Spacer()

                    PriorityButtonPicker(priority: $defaultPriority) { newPriority in
                        self.defaultPriority = newPriority
                        saveDefaults()
                    }
                }
                .padding(.vertical, Theme.spacing4)

                // Assignee - Hidden for local users
                if !AuthManager.shared.isLocalOnlyMode {
                    Picker(NSLocalizedString("tasks.assignee", comment: ""), selection: $defaultAssigneeId) {
                        Text(NSLocalizedString("lists.task_creator", comment: "")).tag(nil as String?)
                        Text(NSLocalizedString("assignee.unassigned", comment: "")).tag("unassigned" as String?)

                        if !memberService.members.isEmpty {
                            Divider()
                            ForEach(memberService.members) { member in
                                Text(member.displayName).tag(member.id as String?)
                            }
                        }
                    }
                    .onChange(of: defaultAssigneeId) { _, _ in
                        saveDefaults()
                    }
                }

                // Due Date
                Picker(NSLocalizedString("tasks.due_date", comment: ""), selection: $defaultDueDate) {
                    Text(NSLocalizedString("lists.none", comment: "")).tag("none")
                    Text(NSLocalizedString("time.today", comment: "")).tag("today")
                    Text(NSLocalizedString("lists.tomorrow", comment: "")).tag("tomorrow")
                    Text(NSLocalizedString("lists.next_week", comment: "")).tag("next_week")
                    Text(NSLocalizedString("lists.next_month", comment: "")).tag("next_month")
                }
                .onChange(of: defaultDueDate) { _, _ in
                    saveDefaults()
                }

                // Due Time
                Picker(NSLocalizedString("tasks.due_time", comment: ""), selection: $defaultDueTime) {
                    Text(NSLocalizedString("lists.all_day", comment: "")).tag(nil as String?)
                    Text("9:00 AM").tag("09:00" as String?)
                    Text("12:00 PM").tag("12:00" as String?)
                    Text("2:00 PM").tag("14:00" as String?)
                    Text("5:00 PM").tag("17:00" as String?)
                    Text("6:00 PM").tag("18:00" as String?)
                    Text("8:00 PM").tag("20:00" as String?)
                }
                .onChange(of: defaultDueTime) { _, _ in
                    saveDefaults()
                }

                // Repeating
                Picker(NSLocalizedString("lists.repeating", comment: ""), selection: $defaultRepeating) {
                    Text(NSLocalizedString("lists.never", comment: "")).tag("never")
                    Text(NSLocalizedString("lists.daily", comment: "")).tag("daily")
                    Text(NSLocalizedString("lists.weekly", comment: "")).tag("weekly")
                    Text(NSLocalizedString("lists.monthly", comment: "")).tag("monthly")
                }
                .onChange(of: defaultRepeating) { _, _ in
                    saveDefaults()
                }
            }

            // The project, board, AI agent, goals and agent policy are on the Project & Agents tab
            // now (ADEV-529, core's `listSettings`).

            // External sync — mirror THIS list to GitHub Issues / Google Tasks.
            // Links are per-user (each member mirrors to their own account);
            // account connect lives in Settings → GitHub Issues / Google Tasks.
            Section {
                // GitHub Issues
                if githubSync.isConnected {
                    if let link = githubSync.links.first(where: { $0.astridListId == list.id }) {
                        HStack {
                            Text("GitHub Issues")
                                .font(Theme.Typography.body())
                            Spacer()
                            Text(link.remoteContainerId)  // owner/repo — human-readable
                                .font(Theme.Typography.caption1())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Button(NSLocalizedString("sync.unlink", comment: "Unlink"), role: .destructive) {
                                _Concurrency.Task { await githubSync.unlink(link.id) }
                            }
                            .font(Theme.Typography.caption1())
                        }
                    } else {
                        Picker("GitHub Issues", selection: $selectedSyncRepo) {
                            Text(NSLocalizedString("sync.not_linked", comment: "Not linked")).tag(nil as String?)
                            ForEach(syncRepos) { repo in
                                Text(repo.name).tag(String?.some(repo.id))
                            }
                        }
                        .onChange(of: selectedSyncRepo) { _, repo in
                            guard let repo else { return }
                            _Concurrency.Task {
                                try? await githubSync.linkList(list.id, repo: repo)
                                selectedSyncRepo = nil
                            }
                        }
                    }
                } else {
                    Text(NSLocalizedString("sync.connect_github_hint", comment: "Connect GitHub hint"))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(.secondary)
                }

                // Google Tasks
                if featureFlags.isEnabled(.googleTasks), googleSync.isConnected {
                    if let link = googleSync.links.first(where: { $0.astridListId == list.id }) {
                        HStack {
                            Text("Google Tasks")
                                .font(Theme.Typography.body())
                            Spacer()
                            Text(googleTasklistDisplayName(for: link))
                                .font(Theme.Typography.caption1())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Button(NSLocalizedString("sync.unlink", comment: "Unlink"), role: .destructive) {
                                _Concurrency.Task { await googleSync.unlink(link.id) }
                            }
                            .font(Theme.Typography.caption1())
                        }
                    } else {
                        Picker("Google Tasks", selection: $selectedSyncTasklist) {
                            Text(NSLocalizedString("sync.not_linked", comment: "Not linked")).tag(nil as String?)
                            Text(NSLocalizedString("sync.new_list", comment: "New List")).tag(String?.some(Self.newGoogleTasklistSelection))
                            ForEach(syncTasklists) { tasklist in
                                Text(tasklist.name).tag(String?.some(tasklist.id))
                            }
                        }
                        .onChange(of: selectedSyncTasklist) { _, tasklist in
                            guard let tasklist else { return }
                            _Concurrency.Task {
                                if tasklist == Self.newGoogleTasklistSelection {
                                    if let created = try? await googleSync.createGoogleTasklistAndLink(
                                        listId: list.id, listName: list.name),
                                       !syncTasklists.contains(where: { $0.id == created.id }) {
                                        syncTasklists.append(created)
                                    }
                                } else {
                                    try? await googleSync.linkList(list.id, tasklistId: tasklist)
                                }
                                selectedSyncTasklist = nil
                            }
                        }
                    }
                } else if featureFlags.isEnabled(.googleTasks) {
                    Text(NSLocalizedString("sync.connect_google_hint", comment: "Connect Google hint"))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(.secondary)
                }
            } header: {
                Text(NSLocalizedString("sync.external_sync", comment: "External sync"))
            } footer: {
                Text(NSLocalizedString("sync.external_footer", comment: "External sync footer"))
            }

            // Recently completed window — picker + inline DatePicker for
            // since-specific-date. Mirrors the web's Advanced — Recently
            // completed window dropdown.
            Section {
                Picker("Recently completed", selection: $recentlyCompletedPresetId) {
                    ForEach(RECENTLY_COMPLETED_PRESETS, id: \.id) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                }
                .onChange(of: recentlyCompletedPresetId) { _, _ in
                    saveRecentlyCompletedWindow()
                }
                if recentlyCompletedPresetId == .sinceSpecificDate {
                    DatePicker(
                        "Since",
                        selection: $recentlyCompletedSpecificDate,
                        displayedComponents: .date
                    )
                    .onChange(of: recentlyCompletedSpecificDate) { _, _ in
                        saveRecentlyCompletedWindow()
                    }
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Controls which completed tasks stay visible in the default filter and in the board's Done column.")
                    .font(.footnote)
            }

            // Danger Zone: the owner's alone, as on Mac (`MacListAdminTab.offersDelete`, ADEV-1631).
            if ListPermissions.canDelete(list, userId: AuthManager.shared.userId) {
                Section(NSLocalizedString("messages.danger_zone", comment: "")) {
                    Button(action: { showingDeleteConfirmation = true }) {
                        HStack {
                            Image(systemName: "trash")
                            Text(NSLocalizedString("lists.delete_list", comment: ""))
                        }
                        .foregroundColor(palette.errorInk)
                    }
                }
            }
        })
        .scrollContentBackground(.hidden)
        .background(palette.bgPrimary)
        .task {
            await loadMembers()
            // External sync state (connect status + linkable containers)
            await githubSync.refreshStatus()
            if featureFlags.isEnabled(.googleTasks) {
                await googleSync.refreshStatus()
            }
            if githubSync.isConnected {
                syncRepos = (try? await RemoteResourceService.shared.getGitHubRepos().repos) ?? []
            }
            if featureFlags.isEnabled(.googleTasks), googleSync.isConnected {
                syncTasklists = (try? await RemoteResourceService.shared.getGoogleTasklists().tasklists) ?? []
            }
        }
        .fullScreenCover(isPresented: $showingImagePicker) {
            ImagePickerView(list: list) { imageUrl in
                saveListImage(imageUrl)
            }
        }
        .alert(NSLocalizedString("lists.delete_list", comment: ""), isPresented: $showingDeleteConfirmation) {
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { }
            Button(NSLocalizedString("actions.delete", comment: ""), role: .destructive) {
                onDelete()
            }
        } message: {
            Text(NSLocalizedString("lists.delete_confirm", comment: ""))
        }
    }

    private func saveBasicInfo() {
        var updated = list
        updated.name = listName
        updated.description = listDescription
        onUpdate(updated)
    }

    private func saveDefaults() {
        var updated = list
        updated.defaultAssigneeId = defaultAssigneeId
        updated.defaultPriority = defaultPriority.rawValue
        updated.defaultDueDate = defaultDueDate
        updated.defaultDueTime = defaultDueTime
        updated.defaultRepeating = defaultRepeating

        AppLog.debug("💾 [ListAdminTab] saveDefaults called:")
        AppLog.debug("  - list.defaultAssigneeId (original): \(list.defaultAssigneeId ?? "nil")")
        AppLog.debug("  - defaultAssigneeId (@State): \(defaultAssigneeId ?? "nil")")
        AppLog.debug("  - updated.defaultAssigneeId: \(updated.defaultAssigneeId ?? "nil")")

        onUpdate(updated)
    }

    private func loadMembers() async {
        do {
            try await memberService.fetchMembers(listId: list.id)
        } catch {
            AppLog.debug("❌ Failed to load members: \(error)")
        }
    }

    /// Human name for a linked Google tasklist — NEVER the opaque id. Resolves
    /// from the live tasklist fetch (self-corrects links whose stored name is
    /// the id from the pre-fix server), then the stored name, then a generic.
    private func googleTasklistDisplayName(for link: ExternalListLinkDTO) -> String {
        if let live = syncTasklists.first(where: { $0.id == link.remoteContainerId })?.name {
            return live
        }
        if let stored = link.remoteContainerName, stored != link.remoteContainerId {
            return stored
        }
        return NSLocalizedString("sync.google_list", comment: "Google list")
    }

    private func saveColor(_ picked: String) {
        guard let color = ListColors.change(from: list.displayColor, to: picked) else { return }
        var updated = list
        updated.color = color
        onUpdate(updated)
    }

    private func saveListImage(_ imageUrl: String) {
        // Clear cached images so new image loads fresh
        ImageCache.shared.clearSecureFilesCache()

        // Update local state immediately for instant preview update
        currentImageUrl = imageUrl

        // OPTIMISTIC UPDATE: Update sidebar immediately (before server roundtrip)
        // Must replace entire array to trigger @Published notification (structs are value types)
        var updatedLists = ListService.shared.lists
        if let index = updatedLists.firstIndex(where: { $0.id == list.id }) {
            updatedLists[index].imageUrl = imageUrl
            ListService.shared.lists = updatedLists  // This triggers @Published
            AppLog.debug("✅ [ListAdminTab] Optimistically updated sidebar image")
        }

        // Update list via onUpdate callback (persists to server in background)
        var updated = list
        updated.imageUrl = imageUrl

        AppLog.debug("📋 [ListAdminTab] Saving list image:")
        AppLog.debug("  - Image URL: \(imageUrl)")

        onUpdate(updated)
    }

    // MARK: - Recently completed window

    private func saveRecentlyCompletedWindow() {
        let window: RecentlyCompletedWindow?
        if recentlyCompletedPresetId == .sinceSpecificDate {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            window = .sinceDate(date: formatter.string(from: recentlyCompletedSpecificDate))
        } else {
            window = presetForValue(recentlyCompletedPresetId)
        }
        var updated = list
        updated.recentlyCompletedWindow = window
        onUpdate(updated)
    }
}
