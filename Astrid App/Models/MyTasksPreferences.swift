import AstridCore
import Foundation
import Combine

/// My Tasks filter preferences synced across devices
// Marked `nonisolated` so its Codable conformance is usable off the main actor, where
// astrid-core's answers are decoded (AITD-320). Only value-type fields, so thread-safe.
nonisolated struct MyTasksPreferences: Codable, Equatable {
    var filterPriority: [Int]?
    var filterAssignee: [String]?
    var filterDueDate: String?
    var filterCompletion: String?
    var sortBy: String?
    var manualSortOrder: [String]?
    // A list's other filters, in a list's own values (ADEV-1556). Nil from an account that never
    // set one.
    var filterAssignedBy: String?
    var filterHiddenStatuses: String?
    var filterRepeating: String?
    var filterInLists: String?
    /// What others assigned to this person and the date filter must not hide: `none`, `recent` or
    /// `all` (ADEV-1744). Nil when never set, and a write without it keeps the saved value.
    var includeAssigned: String?

    init(
        filterPriority: [Int]? = [],
        filterAssignee: [String]? = [],
        filterDueDate: String? = "all",
        filterCompletion: String? = "default",
        sortBy: String? = "auto",
        manualSortOrder: [String]? = nil,
        filterAssignedBy: String? = nil,
        filterHiddenStatuses: String? = nil,
        filterRepeating: String? = nil,
        filterInLists: String? = nil,
        includeAssigned: String? = nil
    ) {
        self.includeAssigned = includeAssigned
        self.filterAssignedBy = filterAssignedBy
        self.filterHiddenStatuses = filterHiddenStatuses
        self.filterRepeating = filterRepeating
        self.filterInLists = filterInLists
        self.filterPriority = filterPriority
        self.filterAssignee = filterAssignee
        self.filterDueDate = filterDueDate
        self.filterCompletion = filterCompletion
        self.sortBy = sortBy
        self.manualSortOrder = manualSortOrder
    }
}

/// Service for managing My Tasks preferences with server sync
@MainActor
class MyTasksPreferencesService: ObservableObject {
    static let shared = MyTasksPreferencesService()

    @Published var preferences: MyTasksPreferences
    private var updateTask: _Concurrency.Task<Void, Never>?

    private let userDefaultsKey = "my_tasks_preferences"

    /// Where the snapshot lives and which core the account write goes to. Injected so a test uses
    /// a defaults suite and an in-memory core of its own rather than the app's (AITD-534).
    private let defaults: UserDefaults
    private let core: @MainActor () -> CoreSession

    init(defaults: UserDefaults = .standard,
         core: @escaping @MainActor () -> CoreSession = { AppCore.shared.session },
         fetchOnInit: Bool = true) {
        self.defaults = defaults
        self.core = core
        // Load from UserDefaults first (offline support)
        if let savedData = defaults.data(forKey: userDefaultsKey),
           let savedPrefs = try? JSONDecoder().decode(MyTasksPreferences.self, from: savedData) {
            self.preferences = savedPrefs
            AppLog.debug("✅ [MyTasksPrefs] Loaded from UserDefaults")
        } else {
            // Start with default preferences
            self.preferences = MyTasksPreferences()
            AppLog.debug("ℹ️ [MyTasksPrefs] Using default preferences")
        }

        // Load from server in background
        guard fetchOnInit else { return }
        _Concurrency.Task {
            await fetchPreferences()
        }
    }

    /// Fetch them from the account through astrid-core, which remembers the answer in its cache
    /// too. The UserDefaults snapshot has already drawn the screen, so a failure here is not one.
    func fetchPreferences() async {
        do {
            let fetched = try await core().run(
                CoreCommand(kind: "refreshMyTasks"), as: MyTasksPreferences.self)
            remember(fetched)
        } catch {
            AppLog.debug("❌ [MyTasksPrefs] Error fetching preferences: \(error)")
        }
    }

    /// Change them: on screen and in UserDefaults at once, to the account 300 ms after the last
    /// change. Not queued when offline — a filter replayed a week later would move a screen under
    /// whoever is looking at it (astrid-core `set_my_tasks_preferences`).
    func updatePreferences(_ updates: MyTasksPreferences) async {
        updateTask?.cancel()
        remember(updates)
        updateTask = _Concurrency.Task {
            try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000)
            guard !_Concurrency.Task.isCancelled else { return }
            var command = CoreCommand(kind: "setMyTasksFilters")
            command.set("filterPriority", updates.filterPriority)
            command.set("filterAssignee", updates.filterAssignee)
            command.set("filterDueDate", updates.filterDueDate)
            command.set("filterCompletion", updates.filterCompletion)
            command.set("sortBy", updates.sortBy)
            command.set("manualSortOrder", updates.manualSortOrder)
            command.set("filterAssignedBy", updates.filterAssignedBy)
            command.set("filterHiddenStatuses", updates.filterHiddenStatuses)
            command.set("filterRepeating", updates.filterRepeating)
            command.set("filterInLists", updates.filterInLists)
            command.set("includeAssigned", updates.includeAssigned)
            do {
                try await core().run(command)
            } catch {
                AppLog.debug("❌ Error updating My Tasks preferences: \(error)")
            }
        }
    }

    private func remember(_ preferences: MyTasksPreferences) {
        self.preferences = preferences
        if let encoded = try? JSONEncoder().encode(preferences) {
            defaults.set(encoded, forKey: userDefaultsKey)
        }
    }

    /// Clear all preferences data on logout
    /// This prevents data leakage between users
    func clearData() {
        // Cancel any pending updates
        updateTask?.cancel()
        updateTask = nil

        // Reset to default preferences
        preferences = MyTasksPreferences()

        // Clear persisted data
        defaults.removeObject(forKey: userDefaultsKey)

        AppLog.debug("🗑️ [MyTasksPrefs] Data cleared for logout")
    }
}
