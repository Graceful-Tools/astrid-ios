import AstridCore
import Foundation

// Marked `nonisolated` so its Codable conformance is usable from nonisolated contexts —
// notably where astrid-core's answers are decoded, off the main actor (AITD-320). The struct
// holds only value-type fields, so it is inherently thread-safe.
nonisolated struct TaskList: Identifiable, Codable, Equatable, Hashable {
    let id: String
    var name: String
    var color: String?
    var imageUrl: String?
    var coverImageUrl: String?
    var privacy: Privacy?  // Optional - not always returned in minimal API responses
    var publicListType: String?
    var ownerId: String?  // Optional - MCP API doesn't return this, only owner object
    var owner: User?
    var admins: [User]?
    var members: [User]?
    var listMembers: [ListMember]?
    var invitations: [ListInvite]?
    var defaultAssigneeId: String?
    var defaultAssignee: User?
    var defaultPriority: Int?
    var defaultRepeating: String?
    var defaultIsPrivate: Bool?
    var defaultDueDate: String?
    var defaultDueTime: String?
    var mcpEnabled: Bool?
    var mcpAccessLevel: String?
    var aiAstridEnabled: Bool?
    var preferredAiProvider: String?
    var fallbackAiProvider: String?
    var githubRepositoryId: String?
    var aiAgentsEnabled: [String]?
    /// Full per-list agent config as the server emits it beside `aiAgentsEnabled`
    /// (added 2026-08-29). Carries the default agent the array cannot express.
    var aiAgentConfig: ListAgentConfig?
    var aiAgentConfiguredBy: String?
    var copyCount: Int?
    var createdAt: Date?
    var updatedAt: Date?
    var description: String?
    var tasks: [Task]?
    var taskCount: Int?
    var isFavorite: Bool?
    var favoriteOrder: Int?
    var isVirtual: Bool?
    var virtualListType: String?
    var sortBy: String?
    var manualSortOrder: [String]?
    /// Whether this list splices subtasks inline (task ba1deb9d). **nil means SHOW** — a list
    /// fetched before the field existed must render exactly as it did. See ListSubtaskVisibility.
    var showSubtasks: Bool?
    /// What this list's backend can do (AITD-466). **nil means classic** — a server older than
    /// the field omits it. Ask through `supportsMultipleAssignees`, not the field.
    var supports: ListSupports?
    /// Which backend holds this list (astrid-web AWTD-1256, spec §11.2): `"github_project"` for a
    /// GitHub Projects board, nil for a classic one. Ask through `isGitHubBacked`, not the field.
    var backend: String?
    /// Whether the sort and filters below are the list's shared default view rather than this
    /// person's own (core ADEV-694, Apple ADEV-698). **nil means the server did not say** — a
    /// server older than the default — which reads as their own view. Ask `ListDefaultView`.
    var followsDefaultView: Bool?

    // Filter settings for virtual lists
    var filterCompletion: String?
    var filterDueDate: String?
    var filterAssignee: String?
    var filterAssignedBy: String?
    var filterRepeating: String?
    var filterPriority: String?
    var filterInLists: String?
    /// The board states this person's view of the list hides (web ADEV-397, Apple ADEV-993): the
    /// hidden column ids, comma-separated, `__inbox__` and `__done__` among them; nil shows all.
    /// The core filters by it, and answers what its picker offers (`ListSortFilterChoices`).
    var filterHiddenStatuses: String?
    /// My Tasks only (`MyTasksPreferences.asList`): what others assigned to the reader and the date
    /// filter must not hide (core ADEV-1731, Apple ADEV-1744). It only adds tasks, so it is not a
    /// filter: Clear leaves it and the "Filtered" line does not name it.
    var includeAssigned: String?
    /// The filters the server sent that this build has no property for, by name (ADEV-1444), so one
    /// the core adds works here at once. Read and written through `subscript(field:)`.
    var otherFilters: [String: String] = [:]

    // ── Project status board (added 2026-05-12 for board parity) ─────
    //
    // `projectId` is set when this list belongs to a project. A project
    // contains both `listType: "regular"` (domain) lists and
    // `listType: "status"` (board column) lists. Inbox and Done are
    // virtual columns derived from task state and are never stored.
    var projectId: String?
    var listType: String?           // "regular" | "status"
    var statusRole: String?         // "ready" | "doing" | "waiting" | "custom" | "inbox" | "done"
    var statusOrder: Int?
    var statusDescription: String?
    var statusCompleted: Bool?
    /// Per-list "Recently completed" window config. `nil` falls back to
    /// the legacy 24h default. See `RecentlyCompletedWindow.swift`.
    var recentlyCompletedWindow: RecentlyCompletedWindow?
    /// The board's own columns, for someone on the list who is outside its project (web ADEV-1624,
    /// core ADEV-1630). **nil means the server did not say**, which is what the list collection
    /// always answers; `[]` means the board has none. Read through `BoardColumnStates`, where a held
    /// project wins.
    var boardStates: [ProjectCustomState]?

    enum Privacy: String, Codable {
        case PRIVATE, SHARED, PUBLIC
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, color, imageUrl, coverImageUrl, privacy, publicListType
        case ownerId, owner, admins, members, listMembers, invitations
        case defaultAssigneeId, defaultAssignee, defaultPriority, defaultRepeating
        case defaultIsPrivate, defaultDueDate, defaultDueTime
        case mcpEnabled, mcpAccessLevel, aiAstridEnabled
        case preferredAiProvider, fallbackAiProvider, githubRepositoryId, aiAgentsEnabled, aiAgentConfig
        case aiAgentConfiguredBy, copyCount
        case createdAt, updatedAt, description, tasks, taskCount
        case isFavorite, favoriteOrder, isVirtual, virtualListType, sortBy, manualSortOrder
        case showSubtasks, supports, backend, followsDefaultView
        case filterCompletion, filterDueDate, filterAssignee, filterAssignedBy
        case filterRepeating, filterPriority, filterInLists, filterHiddenStatuses, includeAssigned
        case projectId, listType, statusRole, statusOrder
        case statusDescription, statusCompleted, recentlyCompletedWindow, boardStates
    }
    
    var displayColor: String {
        color ?? "#3b82f6"
    }

    // MARK: - Memberwise init

    /// The memberwise init Swift stops synthesizing once `init(from:)` exists — same parameter
    /// order as the declarations above, every optional defaulting to nil, so call sites are unchanged.
    init(
        id: String,
        name: String,
        color: String? = nil,
        imageUrl: String? = nil,
        coverImageUrl: String? = nil,
        privacy: Privacy? = nil,
        publicListType: String? = nil,
        ownerId: String? = nil,
        owner: User? = nil,
        admins: [User]? = nil,
        members: [User]? = nil,
        listMembers: [ListMember]? = nil,
        invitations: [ListInvite]? = nil,
        defaultAssigneeId: String? = nil,
        defaultAssignee: User? = nil,
        defaultPriority: Int? = nil,
        defaultRepeating: String? = nil,
        defaultIsPrivate: Bool? = nil,
        defaultDueDate: String? = nil,
        defaultDueTime: String? = nil,
        mcpEnabled: Bool? = nil,
        mcpAccessLevel: String? = nil,
        aiAstridEnabled: Bool? = nil,
        preferredAiProvider: String? = nil,
        fallbackAiProvider: String? = nil,
        githubRepositoryId: String? = nil,
        aiAgentsEnabled: [String]? = nil,
        aiAgentConfig: ListAgentConfig? = nil,
        aiAgentConfiguredBy: String? = nil,
        copyCount: Int? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        description: String? = nil,
        tasks: [Task]? = nil,
        taskCount: Int? = nil,
        isFavorite: Bool? = nil,
        favoriteOrder: Int? = nil,
        isVirtual: Bool? = nil,
        virtualListType: String? = nil,
        sortBy: String? = nil,
        manualSortOrder: [String]? = nil,
        showSubtasks: Bool? = nil,
        filterCompletion: String? = nil,
        filterDueDate: String? = nil,
        filterAssignee: String? = nil,
        filterAssignedBy: String? = nil,
        filterRepeating: String? = nil,
        filterPriority: String? = nil,
        filterInLists: String? = nil,
        projectId: String? = nil,
        listType: String? = nil,
        statusRole: String? = nil,
        statusOrder: Int? = nil,
        statusDescription: String? = nil,
        statusCompleted: Bool? = nil,
        recentlyCompletedWindow: RecentlyCompletedWindow? = nil,
        supports: ListSupports? = nil,
        backend: String? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.imageUrl = imageUrl
        self.coverImageUrl = coverImageUrl
        self.privacy = privacy
        self.publicListType = publicListType
        self.ownerId = ownerId
        self.owner = owner
        self.admins = admins
        self.members = members
        self.listMembers = listMembers
        self.invitations = invitations
        self.defaultAssigneeId = defaultAssigneeId
        self.defaultAssignee = defaultAssignee
        self.defaultPriority = defaultPriority
        self.defaultRepeating = defaultRepeating
        self.defaultIsPrivate = defaultIsPrivate
        self.defaultDueDate = defaultDueDate
        self.defaultDueTime = defaultDueTime
        self.mcpEnabled = mcpEnabled
        self.mcpAccessLevel = mcpAccessLevel
        self.aiAstridEnabled = aiAstridEnabled
        self.preferredAiProvider = preferredAiProvider
        self.fallbackAiProvider = fallbackAiProvider
        self.githubRepositoryId = githubRepositoryId
        self.aiAgentsEnabled = aiAgentsEnabled
        self.aiAgentConfig = aiAgentConfig
        self.aiAgentConfiguredBy = aiAgentConfiguredBy
        self.copyCount = copyCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.description = description
        self.tasks = tasks
        self.taskCount = taskCount
        self.isFavorite = isFavorite
        self.favoriteOrder = favoriteOrder
        self.isVirtual = isVirtual
        self.virtualListType = virtualListType
        self.sortBy = sortBy
        self.manualSortOrder = manualSortOrder
        self.showSubtasks = showSubtasks
        self.filterCompletion = filterCompletion
        self.filterDueDate = filterDueDate
        self.filterAssignee = filterAssignee
        self.filterAssignedBy = filterAssignedBy
        self.filterRepeating = filterRepeating
        self.filterPriority = filterPriority
        self.filterInLists = filterInLists
        self.projectId = projectId
        self.listType = listType
        self.statusRole = statusRole
        self.statusOrder = statusOrder
        self.statusDescription = statusDescription
        self.statusCompleted = statusCompleted
        self.recentlyCompletedWindow = recentlyCompletedWindow
        self.supports = supports
        self.backend = backend
    }

    /// May a task on this list hold several assignees? Classic unless the server says otherwise.
    var supportsMultipleAssignees: Bool { supports?.multipleAssignees ?? false }

    /// Does completing a repeating task here leave it completed, the next occurrence arriving
    /// from the server as a new task? Classic — roll forward in place — unless the server says so.
    var spawnsNextOccurrence: Bool { supports?.repeatMode == .spawn }

    /// Is this list backed by a GitHub Project — so the SERVER mirrors its issues itself, and the
    /// on-device Issues engine must keep off it (`GitHubSyncEligibility`, AITD-491)?
    ///
    /// Read from `backend`. A server older than that field leaves only `supports`, which the web
    /// derives from the backend and from nothing else (`lib/backends/supports.ts`), so a spawning
    /// repeat mode identifies such a list there. Same rule as astrid-core's
    /// `TaskList::is_github_backed` (CONTRACTS D54).
    var isGitHubBacked: Bool {
        guard let backend else { return spawnsNextOccurrence }
        return backend == "github_project"
    }

    // MARK: - Decoding

    /// Hand-written so that ONE field on ONE list can never fail the decode of the whole
    /// `/api/v1/lists` response. On 2026-08-29 a single list carrying `aiAgentsEnabled` in
    /// the server's stored object form `{ enabledTypes, defaultAgentId }` threw a typeMismatch
    /// at `lists[10].aiAgentsEnabled`, and because the array decodes as a unit, every list in
    /// the account vanished ("offline mode, 0 lists"). Everything else is decoded exactly as the
    /// synthesized init would; `encode(to:)` keeps sending the plain array the server has always
    /// accepted.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        imageUrl = try c.decodeIfPresent(String.self, forKey: .imageUrl)
        coverImageUrl = try c.decodeIfPresent(String.self, forKey: .coverImageUrl)
        privacy = try c.decodeIfPresent(Privacy.self, forKey: .privacy)
        publicListType = try c.decodeIfPresent(String.self, forKey: .publicListType)
        ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId)
        owner = try c.decodeIfPresent(User.self, forKey: .owner)
        admins = try c.decodeIfPresent([User].self, forKey: .admins)
        members = try c.decodeIfPresent([User].self, forKey: .members)
        listMembers = try c.decodeIfPresent([ListMember].self, forKey: .listMembers)
        invitations = try c.decodeIfPresent([ListInvite].self, forKey: .invitations)
        defaultAssigneeId = try c.decodeIfPresent(String.self, forKey: .defaultAssigneeId)
        defaultAssignee = try c.decodeIfPresent(User.self, forKey: .defaultAssignee)
        defaultPriority = try c.decodeIfPresent(Int.self, forKey: .defaultPriority)
        defaultRepeating = try c.decodeIfPresent(String.self, forKey: .defaultRepeating)
        defaultIsPrivate = try c.decodeIfPresent(Bool.self, forKey: .defaultIsPrivate)
        defaultDueDate = try c.decodeIfPresent(String.self, forKey: .defaultDueDate)
        defaultDueTime = try c.decodeIfPresent(String.self, forKey: .defaultDueTime)
        mcpEnabled = try c.decodeIfPresent(Bool.self, forKey: .mcpEnabled)
        mcpAccessLevel = try c.decodeIfPresent(String.self, forKey: .mcpAccessLevel)
        aiAstridEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiAstridEnabled)
        preferredAiProvider = try c.decodeIfPresent(String.self, forKey: .preferredAiProvider)
        fallbackAiProvider = try c.decodeIfPresent(String.self, forKey: .fallbackAiProvider)
        githubRepositoryId = try c.decodeIfPresent(String.self, forKey: .githubRepositoryId)

        // `aiAgentsEnabled`: the contract says string[], the server once leaked its stored
        // object form, and null/absent are both common. Accept all three.
        let sibling = try c.decodeIfPresent(ListAgentConfig.self, forKey: .aiAgentConfig)
        if let types = try? c.decodeIfPresent([String].self, forKey: .aiAgentsEnabled) {
            aiAgentsEnabled = types
            aiAgentConfig = sibling
        } else if let embedded = try? c.decodeIfPresent(ListAgentConfig.self, forKey: .aiAgentsEnabled) {
            aiAgentsEnabled = embedded.enabledTypes
            aiAgentConfig = sibling ?? embedded
        } else {
            aiAgentsEnabled = nil
            aiAgentConfig = sibling
        }

        aiAgentConfiguredBy = try c.decodeIfPresent(String.self, forKey: .aiAgentConfiguredBy)
        copyCount = try c.decodeIfPresent(Int.self, forKey: .copyCount)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        tasks = try c.decodeIfPresent([Task].self, forKey: .tasks)
        taskCount = try c.decodeIfPresent(Int.self, forKey: .taskCount)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite)
        favoriteOrder = try c.decodeIfPresent(Int.self, forKey: .favoriteOrder)
        isVirtual = try c.decodeIfPresent(Bool.self, forKey: .isVirtual)
        virtualListType = try c.decodeIfPresent(String.self, forKey: .virtualListType)
        sortBy = try c.decodeIfPresent(String.self, forKey: .sortBy)
        manualSortOrder = try c.decodeIfPresent([String].self, forKey: .manualSortOrder)
        showSubtasks = try c.decodeIfPresent(Bool.self, forKey: .showSubtasks)
        supports = try c.decodeIfPresent(ListSupports.self, forKey: .supports)
        backend = try? c.decodeIfPresent(String.self, forKey: .backend)
        followsDefaultView = try? c.decodeIfPresent(Bool.self, forKey: .followsDefaultView)
        filterCompletion = try c.decodeIfPresent(String.self, forKey: .filterCompletion)
        filterDueDate = try c.decodeIfPresent(String.self, forKey: .filterDueDate)
        filterAssignee = try c.decodeIfPresent(String.self, forKey: .filterAssignee)
        filterAssignedBy = try c.decodeIfPresent(String.self, forKey: .filterAssignedBy)
        filterRepeating = try c.decodeIfPresent(String.self, forKey: .filterRepeating)
        filterPriority = try c.decodeIfPresent(String.self, forKey: .filterPriority)
        filterInLists = try c.decodeIfPresent(String.self, forKey: .filterInLists)
        filterHiddenStatuses = try c.decodeIfPresent(String.self, forKey: .filterHiddenStatuses)
        includeAssigned = try? c.decodeIfPresent(String.self, forKey: .includeAssigned)
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId)
        listType = try c.decodeIfPresent(String.self, forKey: .listType)
        statusRole = try c.decodeIfPresent(String.self, forKey: .statusRole)
        statusOrder = try c.decodeIfPresent(Int.self, forKey: .statusOrder)
        statusDescription = try c.decodeIfPresent(String.self, forKey: .statusDescription)
        statusCompleted = try c.decodeIfPresent(Bool.self, forKey: .statusCompleted)
        recentlyCompletedWindow = try c.decodeIfPresent(RecentlyCompletedWindow.self, forKey: .recentlyCompletedWindow)
        // Free-form on the server, like `Project.customStates`: junk must not fail the list.
        boardStates = (try? c.decodeIfPresent([ProjectCustomState].self, forKey: .boardStates)) ?? nil

        // Text only: anything else under a name this build does not know is not its to read.
        let named = try decoder.container(keyedBy: FilterName.self)
        for name in named.allKeys where CodingKeys(stringValue: name.stringValue) == nil
            && SortFilterField(rawValue: name.stringValue).isFilter {
            otherFilters[name.stringValue] = try? named.decode(String.self, forKey: name)
        }
    }

    // MARK: - Encoding

    /// The name of one of `otherFilters` as a key.
    private struct FilterName: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    /// What the synthesized one would write, and `otherFilters` beside it under their own names,
    /// which it cannot do (ADEV-1444). `testADEV1444_everyFieldOfAListIsEncoded` holds it to
    /// `CodingKeys`.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(imageUrl, forKey: .imageUrl)
        try c.encodeIfPresent(coverImageUrl, forKey: .coverImageUrl)
        try c.encodeIfPresent(privacy, forKey: .privacy)
        try c.encodeIfPresent(publicListType, forKey: .publicListType)
        try c.encodeIfPresent(ownerId, forKey: .ownerId)
        try c.encodeIfPresent(owner, forKey: .owner)
        try c.encodeIfPresent(admins, forKey: .admins)
        try c.encodeIfPresent(members, forKey: .members)
        try c.encodeIfPresent(listMembers, forKey: .listMembers)
        try c.encodeIfPresent(invitations, forKey: .invitations)
        try c.encodeIfPresent(defaultAssigneeId, forKey: .defaultAssigneeId)
        try c.encodeIfPresent(defaultAssignee, forKey: .defaultAssignee)
        try c.encodeIfPresent(defaultPriority, forKey: .defaultPriority)
        try c.encodeIfPresent(defaultRepeating, forKey: .defaultRepeating)
        try c.encodeIfPresent(defaultIsPrivate, forKey: .defaultIsPrivate)
        try c.encodeIfPresent(defaultDueDate, forKey: .defaultDueDate)
        try c.encodeIfPresent(defaultDueTime, forKey: .defaultDueTime)
        try c.encodeIfPresent(mcpEnabled, forKey: .mcpEnabled)
        try c.encodeIfPresent(mcpAccessLevel, forKey: .mcpAccessLevel)
        try c.encodeIfPresent(aiAstridEnabled, forKey: .aiAstridEnabled)
        try c.encodeIfPresent(preferredAiProvider, forKey: .preferredAiProvider)
        try c.encodeIfPresent(fallbackAiProvider, forKey: .fallbackAiProvider)
        try c.encodeIfPresent(githubRepositoryId, forKey: .githubRepositoryId)
        try c.encodeIfPresent(aiAgentsEnabled, forKey: .aiAgentsEnabled)
        try c.encodeIfPresent(aiAgentConfig, forKey: .aiAgentConfig)
        try c.encodeIfPresent(aiAgentConfiguredBy, forKey: .aiAgentConfiguredBy)
        try c.encodeIfPresent(copyCount, forKey: .copyCount)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(tasks, forKey: .tasks)
        try c.encodeIfPresent(taskCount, forKey: .taskCount)
        try c.encodeIfPresent(isFavorite, forKey: .isFavorite)
        try c.encodeIfPresent(favoriteOrder, forKey: .favoriteOrder)
        try c.encodeIfPresent(isVirtual, forKey: .isVirtual)
        try c.encodeIfPresent(virtualListType, forKey: .virtualListType)
        try c.encodeIfPresent(sortBy, forKey: .sortBy)
        try c.encodeIfPresent(manualSortOrder, forKey: .manualSortOrder)
        try c.encodeIfPresent(showSubtasks, forKey: .showSubtasks)
        try c.encodeIfPresent(supports, forKey: .supports)
        try c.encodeIfPresent(backend, forKey: .backend)
        try c.encodeIfPresent(followsDefaultView, forKey: .followsDefaultView)
        try c.encodeIfPresent(filterCompletion, forKey: .filterCompletion)
        try c.encodeIfPresent(filterDueDate, forKey: .filterDueDate)
        try c.encodeIfPresent(filterAssignee, forKey: .filterAssignee)
        try c.encodeIfPresent(filterAssignedBy, forKey: .filterAssignedBy)
        try c.encodeIfPresent(filterRepeating, forKey: .filterRepeating)
        try c.encodeIfPresent(filterPriority, forKey: .filterPriority)
        try c.encodeIfPresent(filterInLists, forKey: .filterInLists)
        try c.encodeIfPresent(filterHiddenStatuses, forKey: .filterHiddenStatuses)
        try c.encodeIfPresent(includeAssigned, forKey: .includeAssigned)
        try c.encodeIfPresent(projectId, forKey: .projectId)
        try c.encodeIfPresent(listType, forKey: .listType)
        try c.encodeIfPresent(statusRole, forKey: .statusRole)
        try c.encodeIfPresent(statusOrder, forKey: .statusOrder)
        try c.encodeIfPresent(statusDescription, forKey: .statusDescription)
        try c.encodeIfPresent(statusCompleted, forKey: .statusCompleted)
        try c.encodeIfPresent(recentlyCompletedWindow, forKey: .recentlyCompletedWindow)
        try c.encodeIfPresent(boardStates, forKey: .boardStates)

        guard !otherFilters.isEmpty else { return }
        var named = encoder.container(keyedBy: FilterName.self)
        for (name, value) in otherFilters { try named.encode(value, forKey: FilterName(stringValue: name)) }
    }
}

/// `list.supports` on the wire: what a list's backend can do that the app would otherwise have
/// to guess. The server adds a key as each capability lands, so every key reads as its classic
/// value when absent and a key this build does not know is ignored.
nonisolated struct ListSupports: Codable, Equatable, Hashable {
    /// A task here may hold several assignees (`assigneeIds`). Classic lists keep at most one.
    var multipleAssignees: Bool
    /// How a repeating task here advances when it is completed (AITD-491). The core acts on it
    /// in `completeTask`; a view reads it through `TaskList.spawnsNextOccurrence`.
    var repeatMode: RepeatMode
    /// The rest of the capabilities (web AWTD-1222). Each is its classic value when absent, so a
    /// server older than a key never hides a control that works. Asked through `TaskCapabilities`.
    var privateTasks: Bool
    var membership: Bool
    var priority: Bool
    var dueDate: Bool
    var comments: Bool
    var fields: Bool
    var deleteTask: DeleteTaskMode

    /// What deleting a task does: a GitHub board takes the item off the project and leaves the
    /// issue. A mode this build does not know reads as the classic one.
    enum DeleteTaskMode: String, Codable, Hashable {
        case delete
        case removeFromList = "remove_from_list"

        init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .delete
        }
    }

    /// On a board that spawns, the completed task stays completed and the server makes the next
    /// occurrence as a new task. A mode this build does not know reads as the classic one.
    enum RepeatMode: String, Codable, Hashable {
        case rollForward = "roll_forward"
        case spawn

        init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .rollForward
        }
    }

    init(multipleAssignees: Bool = false, repeatMode: RepeatMode = .rollForward,
         privateTasks: Bool = true, membership: Bool = true, priority: Bool = true,
         dueDate: Bool = true, comments: Bool = true, fields: Bool = false,
         deleteTask: DeleteTaskMode = .delete) {
        self.multipleAssignees = multipleAssignees
        self.repeatMode = repeatMode
        self.privateTasks = privateTasks
        self.membership = membership
        self.priority = priority
        self.dueDate = dueDate
        self.comments = comments
        self.fields = fields
        self.deleteTask = deleteTask
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        multipleAssignees = try c.decodeIfPresent(Bool.self, forKey: .multipleAssignees) ?? false
        repeatMode = try c.decodeIfPresent(RepeatMode.self, forKey: .repeatMode) ?? .rollForward
        privateTasks = try c.decodeIfPresent(Bool.self, forKey: .privateTasks) ?? true
        membership = try c.decodeIfPresent(Bool.self, forKey: .membership) ?? true
        priority = try c.decodeIfPresent(Bool.self, forKey: .priority) ?? true
        dueDate = try c.decodeIfPresent(Bool.self, forKey: .dueDate) ?? true
        comments = try c.decodeIfPresent(Bool.self, forKey: .comments) ?? true
        fields = try c.decodeIfPresent(Bool.self, forKey: .fields) ?? false
        deleteTask = try c.decodeIfPresent(DeleteTaskMode.self, forKey: .deleteTask) ?? .delete
    }
}

/// `{ enabledTypes, defaultAgentId }` — the shape the server stores and, since 2026-08-29,
/// emits as `aiAgentConfig` beside the plain `aiAgentsEnabled` array.
// Marked `nonisolated` so its Codable conformance is usable from nonisolated contexts —
// notably where astrid-core's answers are decoded, off the main actor (AITD-320). It holds only
// value-type fields, so it is inherently thread-safe.
nonisolated struct ListAgentConfig: Codable, Equatable, Hashable {
    var enabledTypes: [String]
    var defaultAgentId: String?
}

struct ListMember: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var listId: String?
    let userId: String
    let role: String
    var createdAt: Date?
    var updatedAt: Date?
    var user: User?

    init(id: String, listId: String?, userId: String, role: String, createdAt: Date? = nil, updatedAt: Date? = nil, user: User? = nil) {
        self.id = id
        self.listId = listId
        self.userId = userId
        self.role = role
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.user = user
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try container.decode(String.self, forKey: .userId)
        self.role = try container.decode(String.self, forKey: .role)
        self.listId = try container.decodeIfPresent(String.self, forKey: .listId)
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.user = try container.decodeIfPresent(User.self, forKey: .user)
        // id may be missing in embedded list member responses (e.g. create task)
        // Fall back to userId to satisfy Identifiable
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? userId
    }
}

struct ListInvite: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let listId: String
    let email: String
    let role: String
    let token: String
    var createdAt: Date?
    var createdBy: String?
}

// MARK: - Public lists

extension TaskList {
    /// A public list, as the browse endpoints return it.
    ///
    /// Written out by hand in three places before this (task 698717b9 / AITD-319): twice verbatim
    /// in the iOS views, and once on the Mac in a shorter form that dropped `owner`, `createdAt`
    /// and `description`. The missing `owner` was not cosmetic — `role(for:)` consults it, so a
    /// public list opened on the Mac answered the permission question with less information than
    /// the same list opened on iOS.
    init(publicList data: PublicListData) {
        self.init(
            id: data.id,
            name: data.name,
            color: data.color,
            imageUrl: data.imageUrl,
            // The core's catalogue row carries no privacy (AITD-620): a row of the public
            // catalogue is public. A row that does say is believed.
            privacy: (data.privacy ?? "PUBLIC") == "PUBLIC" ? .PUBLIC : .PRIVATE,
            publicListType: data.publicListType,
            ownerId: data.owner?.id,
            owner: data.owner.map { User(id: $0.id, email: $0.email, name: $0.name, image: $0.image) },
            createdAt: data.createdAt,
            updatedAt: data.updatedAt,
            description: data.description
        )
        // The server's open-task count is the badge for a public list (ADEV-888). Dropping it
        // here sent every public badge back to the few tasks synced locally.
        self.taskCount = data.taskCount
    }
}

// MARK: - TaskList Permission Checks
//
// These mirror `astrid-web/lib/list-permissions.ts` — `listMembers` is the
// canonical source of role information on both platforms. The legacy
// `admins` and `members` fields on this struct are kept only so Codable
// decoding still works against the `/api/v1/public/lists` endpoint
// (which synthesizes an `admins` array from `listMembers` for older
// clients). Do NOT consult them when determining a user's role —
// consulting them here would diverge from the web's permission checks.

extension TaskList {
    /// True for status/state rows (Ready/Doing/Waiting/custom project states),
    /// which are never rendered as ordinary lists in sidebars/pickers.
    var isStatusList: Bool { listType == "status" }

    /// A tag rather than a place: a label, a GitHub milestone or a GitHub project iteration
    /// (web `isTagList` in `lib/list-flavors.ts`, astrid-core `TaskList::is_tag_list`; AITD-506).
    /// Drawn as a chip on the task, never as a sidebar list.
    var isTagList: Bool { ["label", "milestone", "iteration"].contains(listType ?? "") }

    /// True for list-shaped destinations users can navigate/file tasks into.
    var isDomainList: Bool { !isStatusList && !isTagList }

    /// The glyph a tag's chip draws, nil for a list: an iteration a date range (web's lucide
    /// `CalendarRange`), a milestone a flag, a label a tag (AITD-506).
    var tagSymbolName: String? {
        switch listType {
        case "iteration": return "calendar"
        case "milestone": return "flag"
        case "label": return "tag"
        default: return nil
        }
    }

    /// User's role on this list, or nil with no access — astrid-core's answer, web's
    /// `getUserRoleInList` (see `ListPermissions`).
    func role(for userId: String) -> ListRole? {
        ListPermissions.access(self, userId: userId).role.flatMap { ListRole(rawValue: $0.rawValue) }
    }

    /// Check if the current user can access settings for this list.
    /// Returns true if user is owner or admin.
    func canUserSaveServerSettings() -> Bool {
        ListPermissions.canEditSettings(self, userId: AuthManager.shared.userId)
    }

    /// Check if a user is a member of this list (owner, admin, or member).
    /// Used to determine if tasks in this list should be visible to the user.
    func isMember(userId: String) -> Bool {
        ListPermissions.access(self, userId: userId).hasExplicitRole
    }
}

enum ListRole: String {
    case owner, admin, member, viewer
}
