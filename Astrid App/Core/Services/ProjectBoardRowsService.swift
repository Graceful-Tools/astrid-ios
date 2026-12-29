import AstridCore
import Combine
import Foundation

/// Which lists each project board shows as rows (AITD-674, web AWTD-1660), answered by astrid-core
/// (AITD-676, core AWTD-1676). The choice is saved per person per project on the server, so every
/// device shows the same rows.
///
/// The core does the reading, the arithmetic and the saving: `projectBoardRows` answers which
/// lists are rows, which could be added and whether one more fits, and keeps its last answer for
/// offline (`fromCache`). `saveProjectBoardRows` adds, removes or replaces. Saving is online only,
/// like web: it is a view preference rather than task data, so it doesn't go through the Outbox.
/// A save shows at once and goes back to the previous rows if the core refuses it, with
/// `saveFailed` set so the board can say so.
@MainActor
final class ProjectBoardRowsService: ObservableObject {
    static let shared = ProjectBoardRowsService()

    /// The core's answer for one project board.
    nonisolated struct Answer: Equatable, Decodable, Sendable {
        let projectId: String
        /// What the server has saved; nil when nothing has been, so the project's own lists draw.
        let savedListIds: [String]?
        /// The rows to draw, in order.
        let rowListIds: [String]
        /// What *Add list* offers, sorted by name.
        let candidateListIds: [String]
        /// Whether one more row fits.
        let canAddRow: Bool
        /// The person's saved project view (ADEV-766, web ADEV-735); nil when the server sent none.
        var view: ProjectView?
        /// The core served its last kept answer because the server could not be reached.
        let fromCache: Bool
    }

    /// The person's project view as the server keeps it (ADEV-766): each field nil when unset. Saved
    /// beside the rows so every device opens the project the same way.
    nonisolated struct ProjectView: Equatable, Decodable, Sendable {
        var viewMode: String?
        var sortBy: String?
        var filterPriority: String?
        var filterAssignee: String?
        var filterDueDate: String?
        var filterCompletion: String?
        var filterRepeating: String?
        var filterAssignedBy: String?
        var filterInLists: String?
        var defaultListId: String?

        init(viewMode: String? = nil, sortBy: String? = nil) {
            self.viewMode = viewMode
            self.sortBy = sortBy
        }
    }

    /// Each project's last answer. A missing key means not loaded yet.
    @Published private(set) var answers: [String: Answer] = [:]
    /// Each project's view: the last answer's, or a choice still being saved. Kept apart from
    /// `answers` so a choice shows at once even before the first answer has come.
    @Published private(set) var views: [String: ProjectView] = [:]
    /// The project whose last save failed, so its board can show the error.
    @Published var saveFailed: String?

    private let run: @Sendable (CoreCommand) async throws -> Answer

    /// - Parameter run: how to ask the core; the app's own session by default.
    init(run: (@Sendable (CoreCommand) async throws -> Answer)? = nil) {
        self.run = run ?? { command in
            try await AppCore.shared.session.run(command, as: Answer.self)
        }
        // A UI test's stand-in project opens on its board (ADEV-1145).
        if UITestSession.opensProjectBoard {
            views[UITestSession.projectBoardId] = ProjectView(viewMode: ProjectViewMode.board)
            #if DEBUG
            if let mode = UITestProjectTasks.viewMode {
                views[UITestSession.projectBoardId] = ProjectView(viewMode: mode)
            }
            #endif
        }
    }

    /// Whether `projectId` has an answer yet.
    func isLoaded(_ projectId: String) -> Bool { answers.keys.contains(projectId) }

    /// The lists to draw as rows for `projectId`, in order; empty until the first answer.
    func rowIds(projectId: String) -> [String] { answers[projectId]?.rowListIds ?? [] }

    /// What *Add list* offers for `projectId`.
    func candidateIds(projectId: String) -> [String] { answers[projectId]?.candidateListIds ?? [] }

    /// Whether one more row fits on `projectId`'s board.
    func canAddRow(projectId: String) -> Bool { answers[projectId]?.canAddRow ?? false }

    /// The project's view mode: board only when the person chose it; a phone opens a project in list
    /// view (spec decision 4).
    func viewMode(projectId: String) -> String {
        views[projectId]?.viewMode == ProjectViewMode.board ? ProjectViewMode.board : ProjectViewMode.list
    }

    /// The project's sort, or nil for the automatic one (the core's phone default).
    func sortBy(projectId: String) -> String? {
        guard let sort = views[projectId]?.sortBy, sort != ProjectViewSort.automatic else { return nil }
        return sort
    }

    /// The default list the person chose for `projectId` (ADEV-765), as saved; nil when none was.
    /// Whether it is still one of the project's, and what stands in for it, is the core's
    /// (`ProjectViewRule.newTaskListId`).
    func defaultListId(projectId: String) -> String? { views[projectId]?.defaultListId }

    /// The project view's saved list filter (`list:<id>`), for where a new task goes.
    func filterInLists(projectId: String) -> String? { views[projectId]?.filterInLists }

    func saveDefaultList(_ listId: String, projectId: String) async {
        var view = views[projectId] ?? ProjectView()
        view.defaultListId = listId
        await saveView(projectId: projectId, field: "defaultListId", value: listId, showing: view)
    }

    func saveViewMode(_ mode: String, projectId: String) async {
        var view = views[projectId] ?? ProjectView()
        view.viewMode = mode
        await saveView(projectId: projectId, field: "viewMode", value: mode, showing: view)
    }

    func saveSort(_ sort: String, projectId: String) async {
        var view = views[projectId] ?? ProjectView()
        view.sortBy = sort
        await saveView(projectId: projectId, field: "sortBy", value: sort, showing: view)
    }

    /// Read the rows. Failure leaves what was there.
    func load(projectId: String) async {
        #if DEBUG
        await UITestProjectTasks.seedOnce()
        #endif
        var command = CoreCommand(kind: "projectBoardRows")
        command.set("projectId", projectId)
        do {
            keep(try await run(command))
        } catch {
            AppLog.debug("❌ [ProjectBoardRows] load failed: \((error as NSError).localizedDescription)")
        }
    }

    func addRow(projectId: String, listId: String) async {
        let current = rowIds(projectId: projectId)
        guard !current.contains(listId) else { return }
        await save(projectId: projectId, field: "addListId", value: listId, showing: current + [listId])
    }

    func removeRow(projectId: String, listId: String) async {
        let current = rowIds(projectId: projectId)
        await save(projectId: projectId, field: "removeListId", value: listId,
                   showing: current.filter { $0 != listId })
    }

    /// Move a row one place up or down (List Settings' board rows editor, ADEV-541); a move with
    /// nowhere to go sends nothing.
    func moveRow(projectId: String, listId: String, up: Bool) async {
        guard let moved = BoardRowsEditing.moving(listId, up: up, in: rowIds(projectId: projectId)) else { return }
        await save(projectId: projectId, listIds: moved)
    }

    /// Save `listIds` as the board's rows, in order.
    func save(projectId: String, listIds: [String]) async {
        await save(projectId: projectId, field: "listIds", value: listIds, showing: listIds)
    }

    /// Shows `showing` at once, keeps the core's answer, and goes back to the previous rows if the
    /// save fails.
    private func save(projectId: String, field: String, value: some Encodable & Sendable,
                      showing: [String]) async {
        let previous = answers[projectId]
        if let previous {
            answers[projectId] = Answer(projectId: projectId, savedListIds: showing, rowListIds: showing,
                                        candidateListIds: previous.candidateListIds.filter { !showing.contains($0) },
                                        canAddRow: previous.canAddRow, view: previous.view,
                                        fromCache: previous.fromCache)
        }
        if saveFailed == projectId { saveFailed = nil }
        var command = CoreCommand(kind: "saveProjectBoardRows")
        command.set("projectId", projectId)
        command.set(field, value)
        do {
            keep(try await run(command))
        } catch {
            AppLog.debug("❌ [ProjectBoardRows] save failed: \((error as NSError).localizedDescription)")
            if let previous { answers[projectId] = previous } else { answers.removeValue(forKey: projectId) }
            saveFailed = projectId
        }
    }

    /// Save one field of the project view (ADEV-766): shows `showing` at once, sends only that field
    /// as the core's `view` patch so the rows are left alone, and goes back if the save fails.
    private func saveView(projectId: String, field: String, value: String, showing: ProjectView) async {
        let previous = views[projectId]
        views[projectId] = showing
        if saveFailed == projectId { saveFailed = nil }
        var command = CoreCommand(kind: "saveProjectBoardRows")
        command.set("projectId", projectId)
        command.set("view", CoreFields(fields: [field: .value(value)]))
        do {
            keep(try await run(command))
        } catch {
            AppLog.debug("❌ [ProjectBoardRows] view save failed: \((error as NSError).localizedDescription)")
            views[projectId] = previous
            saveFailed = projectId
        }
    }

    /// Keep the core's answer, and its view when it has one.
    private func keep(_ answer: Answer) {
        answers[answer.projectId] = answer
        if let view = answer.view { views[answer.projectId] = view }
    }

    /// Forget everything — on sign-out.
    func clear() {
        answers = [:]
        views = [:]
        saveFailed = nil
    }
}
