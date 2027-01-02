import AstridCore
import Foundation
import Combine

/// The boards (projects) — through astrid-core.
///
/// The core caches every board, refreshes them on each sync pass (dropping one deleted
/// elsewhere), and makes and deletes them online: a board is a structure the server numbers and
/// seeds with its status columns, not a local fact. This service keeps the `projects` the board
/// views bind to and reads them back when the core says something moved.
@MainActor
class ProjectService: ObservableObject {
    static let shared = ProjectService()

    @Published var projects: [Project] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private var core: CoreSession { AppCore.shared.session }

    private init() {
        // Boards draw their columns from these on the first frame, offline included.
        if let cached = try? core.runBlocking(CoreCommand(kind: "projects"), as: [Project].self) {
            projects = cached
        }
    }

    /// Read the cached boards again — after a sync pass, or anything the core could not describe.
    func coreDidChange(_ change: CoreChange) {
        switch change {
        // Not `.needsSync`: that asks for a pass, and the pass's own `.synced` brings the boards.
        case .synced, .delivered, .unknown:
            _Concurrency.Task { await self.reload() }
        default:
            break
        }
    }

    func reload() async {
        guard let cached = try? await core.run(CoreCommand(kind: "projects"), as: [Project].self),
              cached != projects else { return }
        projects = cached
        // Who may move which list where depends on the projects too (AITD-681).
        ListService.shared.refreshProjectMoves()
    }

    // MARK: - Server operations

    /// Create a board; the server seeds its status columns.
    @discardableResult
    func createProject(
        name: String,
        description: String? = nil,
        color: String? = nil,
        imageUrl: String? = nil
    ) async throws -> Project {
        var command = CoreCommand(kind: "createProject", ["name": .value(name)])
        command.set("description", description)
        command.set("color", color)
        command.set("imageUrl", imageUrl)
        let project = try await core.run(command, as: Project.self)
        await reloadWithLists()
        return project
    }

    /// Create a project FOR a specific list, atomically: a single
    /// `POST /api/v1/projects/from-list` creates the project AND attaches the
    /// list in one server-side transaction. This replaces the old two-step
    /// (POST project, then PUT list) flow whose middle failure left an empty,
    /// same-named orphan project — root cause of the bug reported on 2026-05-12.
    /// The returned project's `lists` already contains the attached domain list
    /// (now `listType: regular`) plus the seeded status columns.
    @discardableResult
    func createBoardForList(_ list: TaskList) async throws -> Project {
        let project = try await core.run(
            CoreCommand(kind: "createBoardForList", ["listId": .value(list.id)]), as: Project.self)
        // The core cached the seeded columns and attached the list: without them the board has
        // no columns until the next pass, which reads as "Create Board didn't work".
        await reloadWithLists()
        return project
    }

    /// Delete a board (owner only). The core mirrors the server's cascade: its lists detached,
    /// kept; the status lists, which every board shares, untouched.
    @discardableResult
    func deleteProject(id: String) async throws -> DeleteProjectResponse {
        let response = try await core.run(
            CoreCommand(kind: "deleteProject", ["projectId": .value(id)]), as: DeleteProjectResponse.self)
        await reloadWithLists()
        return response
    }

    /// Rename or edit a board (ADEV-65; core `updateProject`, web `PATCH /api/v1/projects/:id`,
    /// owner or project admin). Only the fields the edit names are sent. The core takes the edit
    /// into its cache first and puts it back if the server refuses. Online only.
    @discardableResult
    func updateProject(id: String, edit: ProjectEdit) async throws -> Project {
        var command = CoreCommand(kind: "updateProject", ["projectId": .value(id)])
        command.set("name", edit.name)
        command.set("description", edit.description)
        command.set("color", edit.color)
        command.set("key", edit.key)
        do {
            let project = try await core.run(command, as: Project.self)
            await reload()
            return project
        } catch {
            // The core rolled its cache back; draw what it holds now.
            await reload()
            throw error
        }
    }

    // MARK: - Board columns (ADEV-540)

    /// The board's editable columns for `listId`'s project, from the cache (core `listMembers`).
    func boardStatuses(listId: String) async throws -> [BoardColumnStatus] {
        try await core.run(Self.boardStatusesCommand(listId: listId), as: BoardColumnStatus.Answer.self).statuses
    }

    /// Add, rename, move or remove a column. Online: core posts to the board's
    /// `/api/v1/projects/{id}/statuses` and refuses a bad name in the web's words before sending.
    func addBoardStatus(listId: String, name: String) async throws {
        try await writeBoardStatus(Self.addBoardStatusCommand(listId: listId, name: name))
    }

    func renameBoardStatus(listId: String, role: String, name: String) async throws {
        try await writeBoardStatus(Self.renameBoardStatusCommand(listId: listId, role: role, name: name))
    }

    func moveBoardStatus(listId: String, role: String, up: Bool) async throws {
        try await writeBoardStatus(Self.moveBoardStatusCommand(listId: listId, role: role, up: up))
    }

    func removeBoardStatus(listId: String, role: String) async throws {
        try await writeBoardStatus(Self.removeBoardStatusCommand(listId: listId, role: role))
    }

    private func writeBoardStatus(_ command: CoreCommand) async throws {
        _ = try await core.run(command, as: BoardColumnStatus.WriteAnswer.self)
        // The board views draw their columns from the projects.
        await reload()
    }

    nonisolated static func boardStatusesCommand(listId: String) -> CoreCommand {
        CoreCommand(kind: "listMembers", ["listId": .value(listId)])
    }

    nonisolated static func addBoardStatusCommand(listId: String, name: String) -> CoreCommand {
        CoreCommand(kind: "addBoardStatus", ["listId": .value(listId), "name": .value(name)])
    }

    nonisolated static func renameBoardStatusCommand(listId: String, role: String, name: String) -> CoreCommand {
        CoreCommand(kind: "renameBoardStatus",
                    ["listId": .value(listId), "role": .value(role), "name": .value(name)])
    }

    nonisolated static func moveBoardStatusCommand(listId: String, role: String, up: Bool) -> CoreCommand {
        CoreCommand(kind: "reorderBoardStatus",
                    ["listId": .value(listId), "role": .value(role), "direction": .value(up ? "up" : "down")])
    }

    nonisolated static func removeBoardStatusCommand(listId: String, role: String) -> CoreCommand {
        CoreCommand(kind: "removeBoardStatus", ["listId": .value(listId), "role": .value(role)])
    }

    private func reloadWithLists() async {
        await reload()
        await ListService.shared.reload()
    }

    /// Look up a single project from the cache. The board UI uses this
    /// to resolve a project's status-list ordering when rendering.
    func project(id: String) -> Project? {
        projects.first { $0.id == id }
    }
}

/// The fields a project edit changes — nil leaves a field as it is (ADEV-65). An empty
/// `description` clears it.
nonisolated struct ProjectEdit: Equatable {
    var name: String?
    var description: String?
    var color: String?
    /// What its tasks are numbered with. The server lets only the owner change it.
    var key: String?

    var isEmpty: Bool { name == nil && description == nil && color == nil && key == nil }
}
