import Foundation

/// Manages shared data between main app and Share Extension via App Group
class ShareDataManager {
    static let shared = ShareDataManager()

    /// The App Group both the app and the Share Extension use to hand files and tasks to each
    /// other. It must appear in BOTH targets' entitlements, and be registered in the developer
    /// portal — otherwise `containerURL(forSecurityApplicationGroupIdentifier:)` returns nil and
    /// every share silently goes nowhere.
    ///
    /// Not private, so a test can assert the app is actually entitled to it. This was wrong from
    /// the initial commit until 2026-08-27: the SHARE EXTENSION and this file named
    /// `group.cc.astrid.app` while the app was entitled to the identifier below, so the app
    /// logged `container_create_or_lookup_app_group_path_by_app_group_identifier: client is not
    /// entitled` and shared content never arrived. The app's group is the registered one, so the
    /// extension moved to it. `ShareExtensionAppGroupTests` guards the pair now.
    ///
    /// Read from the target's Info.plist (`AppGroupIdentifier`) so a brand built as its own app
    /// (the Whitelabel configuration) uses ITS group; absent, Astrid's.
    static let appGroupIdentifier =
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String)
            .flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        ?? "group.gracefultools.astrid"

    /// The App Group container, or nil when this process is not entitled to the group — then
    /// every read and write throws `appGroupNotConfigured` rather than quietly going nowhere.
    private let sharedContainerURL: URL?

    private var pendingTasksURL: URL? {
        sharedContainerURL?.appendingPathComponent("pending_tasks.json")
    }

    private var sharedFilesDirectory: URL? {
        sharedContainerURL?.appendingPathComponent("shared_files")
    }

    private convenience init() {
        #if os(macOS)
        // The Mac app has no Share Extension and no App Group entitlement. Unlike iOS, macOS
        // answers with a path anyway, and touching it can ask the person about other apps' data.
        self.init(containerURL: nil)
        #else
        self.init(containerURL: FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier))
        #endif
    }

    /// A manager over `containerURL` — a test's temporary directory, or nil for an App Group the
    /// process cannot open (AITD-542).
    init(containerURL: URL?) {
        sharedContainerURL = containerURL
        // Create shared files directory if it doesn't exist
        if let sharedFilesDir = sharedFilesDirectory {
            try? FileManager.default.createDirectory(at: sharedFilesDir, withIntermediateDirectories: true)
        }
    }

    // MARK: - Whose shares these are (ADEV-1655)

    private var ownerURL: URL? {
        sharedContainerURL?.appendingPathComponent("share_owner.txt")
    }

    /// The person signed in to the app, left here by the app because the extension cannot ask.
    /// Every share queued is stamped with it. Nil before anybody signed in, or after a sign-out.
    var ownerId: String? {
        get {
            guard let url = ownerURL, let id = try? String(contentsOf: url, encoding: .utf8), !id.isEmpty else { return nil }
            return id
        }
        set {
            guard let url = ownerURL else { return }
            if let newValue {
                try? Data(newValue.utf8).write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Forget everything the departing person left: waiting shares, their files, the composer's
    /// lists and whose they were.
    func clearForSignOut() {
        if let url = pendingTasksURL { try? FileManager.default.removeItem(at: url) }
        if let directory = sharedFilesDirectory,
           let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        clearComposer()
        ownerId = nil
    }

    // MARK: - Save Shared Task

    /// Save a new shared task from Share Extension
    func saveSharedTask(_ taskData: SharedTaskData) throws {
        AppLog.debug("📤 [ShareDataManager] Saving shared task: \(taskData.title)")

        var pendingTasks = try loadPendingTasks()
        let item = SharedTaskItem(data: taskData, status: .pending, ownerId: ownerId)
        pendingTasks.append(item)

        try savePendingTasks(pendingTasks)
        AppLog.debug("✅ [ShareDataManager] Shared task saved. Total pending: \(pendingTasks.count)")
    }

    // MARK: - Load Pending Tasks

    /// Load all pending tasks (called by main app)
    func loadPendingTasks() throws -> [SharedTaskItem] {
        guard let url = pendingTasksURL else {
            throw ShareDataError.appGroupNotConfigured
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            AppLog.debug("📭 [ShareDataManager] No pending tasks file found")
            return []
        }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // Dropped, not thrown: `saveSharedTask` loads first, so one unreadable file used to fail
        // every share after it, for good (AITD-542). An entry this build cannot read costs only
        // that entry.
        guard let entries = try? decoder.decode([LossyItem].self, from: data) else {
            AppLog.debug("⚠️ [ShareDataManager] Pending tasks file is unreadable — dropping it")
            try? FileManager.default.removeItem(at: url)
            return []
        }
        let tasks = entries.compactMap(\.item)
        AppLog.debug("📥 [ShareDataManager] Loaded \(tasks.count) pending tasks")
        return tasks
    }

    // MARK: - Update Task Status

    /// Update status of a shared task
    func updateTaskStatus(taskId: String, status: SharedTaskStatus, createdTaskId: String? = nil, error: String? = nil) throws {
        var pendingTasks = try loadPendingTasks()

        guard let index = pendingTasks.firstIndex(where: { $0.data.id == taskId }) else {
            AppLog.debug("⚠️ [ShareDataManager] Task not found: \(taskId)")
            return
        }

        pendingTasks[index].status = status
        pendingTasks[index].updatedAt = Date()
        if let createdTaskId = createdTaskId {
            pendingTasks[index].taskId = createdTaskId
        }
        if let error = error {
            pendingTasks[index].errorMessage = error
        }

        try savePendingTasks(pendingTasks)
        AppLog.debug("✅ [ShareDataManager] Updated task \(taskId) status to \(status.rawValue)")
    }

    // MARK: - Remove Completed Tasks

    /// Remove completed tasks from pending list
    func removeCompletedTasks() throws {
        var pendingTasks = try loadPendingTasks()
        let beforeCount = pendingTasks.count

        pendingTasks.removeAll { $0.status == .completed }

        try savePendingTasks(pendingTasks)
        AppLog.debug("🗑️ [ShareDataManager] Removed \(beforeCount - pendingTasks.count) completed tasks")
    }

    // MARK: - The share composer (ADEV-962)

    private var composerURL: URL? {
        sharedContainerURL?.appendingPathComponent("share_composer.json")
    }

    /// Written by the app: core's `share` composer for the signed-in person's lists.
    func saveComposer(_ composer: SharedComposer) throws {
        guard let url = composerURL else { throw ShareDataError.appGroupNotConfigured }
        try JSONEncoder().encode(composer).write(to: url, options: .atomic)
    }

    /// Read by the extension; nil when the app has not written one (or it cannot be read), and
    /// then the sheet files into the default list as it always did.
    func loadComposer() -> SharedComposer? {
        guard let url = composerURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SharedComposer.self, from: data)
    }

    /// Removed on sign-out, so the next person's share never offers the last person's lists.
    func clearComposer() {
        guard let url = composerURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - File Management

    /// Copy file to shared container
    func copyFileToSharedContainer(from sourceURL: URL) throws -> URL {
        guard let sharedFilesDir = sharedFilesDirectory else {
            throw ShareDataError.appGroupNotConfigured
        }

        // Create unique filename
        let fileExtension = sourceURL.pathExtension
        let uniqueFilename = "\(UUID().uuidString).\(fileExtension)"
        let destinationURL = sharedFilesDir.appendingPathComponent(uniqueFilename)

        // Copy file
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        AppLog.debug("📁 [ShareDataManager] Copied file to shared container: \(uniqueFilename)")

        return destinationURL
    }

    /// Delete file from shared container
    func deleteSharedFile(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
        AppLog.debug("🗑️ [ShareDataManager] Deleted shared file: \(url.lastPathComponent)")
    }

    /// Clean up old shared files (older than 7 days)
    func cleanupOldFiles() throws {
        guard let sharedFilesDir = sharedFilesDirectory else { return }

        let fileManager = FileManager.default
        let files = try fileManager.contentsOfDirectory(at: sharedFilesDir, includingPropertiesForKeys: [.creationDateKey])

        let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)

        for fileURL in files {
            if let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path),
               let creationDate = attributes[.creationDate] as? Date,
               creationDate < sevenDaysAgo {
                try? fileManager.removeItem(at: fileURL)
                AppLog.debug("🗑️ [ShareDataManager] Cleaned up old file: \(fileURL.lastPathComponent)")
            }
        }
    }

    // MARK: - Private Helpers

    private func savePendingTasks(_ tasks: [SharedTaskItem]) throws {
        guard let url = pendingTasksURL else {
            throw ShareDataError.appGroupNotConfigured
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted

        let data = try encoder.encode(tasks)
        try data.write(to: url, options: .atomic)
    }

    /// One queue entry, or nil when it does not decode.
    private struct LossyItem: Decodable {
        let item: SharedTaskItem?
        init(from decoder: Decoder) throws {
            item = try? SharedTaskItem(from: decoder)
        }
    }

    // MARK: - Validation

    /// Check if App Group is properly configured
    func validateAppGroupAccess() -> Bool {
        guard let containerURL = sharedContainerURL else {
            AppLog.debug("❌ [ShareDataManager] App Group not configured: \(Self.appGroupIdentifier)")
            return false
        }

        AppLog.debug("✅ [ShareDataManager] App Group access validated: \(containerURL.path)")
        return true
    }
}

// MARK: - Errors

enum ShareDataError: LocalizedError {
    case appGroupNotConfigured
    case fileNotFound
    case invalidData

    var errorDescription: String? {
        switch self {
        case .appGroupNotConfigured:
            return "App Group '\(ShareDataManager.appGroupIdentifier)' is not configured. Please add it to both app and extension entitlements."
        case .fileNotFound:
            return "Shared file not found"
        case .invalidData:
            return "Invalid shared data format"
        }
    }
}
