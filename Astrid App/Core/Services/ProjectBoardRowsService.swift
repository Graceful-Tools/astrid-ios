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

    /// The person's project view as the server keeps it (ADEV-766): a field it leaves out is unset.
    /// Saved beside the rows so every device opens the project the same way. Every text field is
    /// kept under the server's own name, so a filter added there needs nothing here (ADEV-1451).
    nonisolated struct ProjectView: Equatable, Decodable, Sendable {
        private(set) var fields: [SortFilterField: String] = [:]

        init(viewMode: String? = nil, sortBy: String? = nil) {
            self[.viewMode] = viewMode
            self[.sortBy] = sortBy
        }

        init(from decoder: Decoder) throws {
            for (name, value) in try decoder.singleValueContainer().decode([String: JSONValue].self) {
                if case .string(let text) = value { self[SortFilterField(rawValue: name)] = text }
            }
        }

        subscript(field: SortFilterField) -> String? {
            get { fields[field] }
            set { fields[field] = newValue }
        }

        var viewMode: String? { self[.viewMode] }
        var sortBy: String? { self[.sortBy] }
        var defaultListId: String? {
            get { self[.defaultListId] }
            set { self[.defaultListId] = newValue }
        }

        /// This view with `patch` written over it.
        func applying(_ patch: SortFilterPatch) -> ProjectView {
            var view = self
            for (field, value) in patch { view[field] = value }
            return view
        }
    }

    /// Each project's last answer. A missing key means not loaded yet.
    @Published private(set) var answers: [String: Answer] = [:]
    /// Each project's view: the last answer's, or a choice still being saved. Kept apart from
    /// `answers` so a choice shows at once even before the first answer has come.
    @Published private(set) var views: [String: ProjectView] = [:]
    /// The project whose last save failed, so its board can show the error.
    @Published var saveFailed: String?

    /// Each project's view as the server last had it, and the changes not saved yet, oldest first
    /// (ADEV-1440). `views` is the one with the other written over it, so an answer or a refusal
    /// about one change never undoes another.
    private var confirmedViews: [String: ProjectView] = [:]
    private var pendingPatches: [String: [(id: UUID, patch: SortFilterPatch)]] = [:]
    /// Each project's last view save: the next waits for it, so they reach the server in order.
    private var viewSaves: [String: _Concurrency.Task<Void, Never>] = [:]
    /// How many view saves each project has finished, to tell an answer asked for before one.
    private var viewRevisions: [String: Int] = [:]
    /// Counts sign-outs; a save from before one is dropped.
    private var generation = 0

    private let run: @Sendable (CoreCommand) async throws -> Answer

    /// - Parameter run: how to ask the core; the app's own session by default.
    init(run: (@Sendable (CoreCommand) async throws -> Answer)? = nil) {
        self.run = run ?? { command in
            #if DEBUG
            if UITestProject.isOn { return try await UITestProject.answer(command) }
            #endif
            return try await AppCore.shared.session.run(command, as: Answer.self)
        }
        // A UI test's stand-in project opens on its board (ADEV-1145).
        if UITestSession.opensProjectBoard {
            var mode = ProjectViewMode.board
            #if DEBUG
            mode = UITestProjectTasks.viewMode ?? mode
            #endif
            confirmedViews[UITestSession.projectBoardId] = ProjectView(viewMode: mode)
            showView(UITestSession.projectBoardId)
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
    func filterInLists(projectId: String) -> String? { views[projectId]?[.filterInLists] }

    func saveDefaultList(_ listId: String, projectId: String) async {
        await saveView([.defaultListId: listId], projectId: projectId)
    }

    func saveViewMode(_ mode: String, projectId: String) async {
        await saveView([.viewMode: mode], projectId: projectId)
    }

    func saveSort(_ sort: String, projectId: String) async {
        await saveView([.sortBy: sort], projectId: projectId)
    }

    // MARK: - Sort & Filters (ADEV-1440)

    /// The project view as the core reads it: every saved filter, in the sort in force here.
    func savedView(projectId: String, sortBy: String?) -> TaskList {
        ProjectViewRule.savedView(views[projectId], sortBy: sortBy)
    }

    /// Whether the server's view of `projectId` has come: until then `savedView` has no filter it does
    /// not know of yet (ADEV-1754).
    func isViewLoaded(_ projectId: String) -> Bool { confirmedViews[projectId] != nil }

    /// The rows of the project's Sort & Filters, set as the view is saved now (ADEV-1451). `lists`
    /// and `projects` are the ones the person can see.
    func sortFilterRows(projectId: String, lists: [TaskList], projects: [Project], wide: Bool) -> [ListSortFilterChoices.Row] {
        let rowIds = Set(rowIds(projectId: projectId))
        return ListSortFilterChoices.projectRows(
            projectId: projectId, savedListIds: answers[projectId]?.savedListIds,
            view: savedView(projectId: projectId, sortBy: sortBy(projectId: projectId)),
            lists: lists, projects: projects,
            people: ListMemberService.people(on: lists.filter { rowIds.contains($0.id) }), wide: wide)
    }

    /// Save one of the form's fields; nil clears it. A filter set to its "off" value is cleared too,
    /// which is how web saves it; the sort is saved as chosen, because each screen's default sort
    /// differs.
    func save(_ field: SortFilterField, _ value: String?, projectId: String) async {
        let off = field != .sortBy && value == field.off
        await saveView([field: off ? nil : value], projectId: projectId)
    }

    /// Clear the filters in one write, as the project's "Filtered" line says to (ADEV-1708): the sort
    /// stays, and `onBoard` leaves the completion filter, which a board does not apply.
    func clearFilters(projectId: String, onBoard: Bool = false) async {
        let view = savedView(projectId: projectId, sortBy: sortBy(projectId: projectId))
        // No names are drawn from this answer, so no lists are handed over.
        guard let clear = FilteredLineRule.project(projectId, view: view, onBoard: onBoard,
                                                   lists: [], projects: [])?.clear else { return }
        let patch = clear.action.patch.map { field, value in (field, value == field.off ? nil : value) }
        await saveView(SortFilterPatch(uniqueKeysWithValues: patch), projectId: projectId)
    }

    /// Read the rows. Failure leaves what was there.
    func load(projectId: String) async {
        #if DEBUG
        await UITestProjectTasks.seedOnce()
        #endif
        var command = CoreCommand(kind: "projectBoardRows")
        command.set("projectId", projectId)
        let asked = viewRevisions[projectId]
        do {
            keep(try await run(command), askedAt: asked)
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
        let asked = viewRevisions[projectId]
        do {
            keep(try await run(command), askedAt: asked)
        } catch {
            AppLog.debug("❌ [ProjectBoardRows] save failed: \((error as NSError).localizedDescription)")
            if let previous { answers[projectId] = previous } else { answers.removeValue(forKey: projectId) }
            saveFailed = projectId
        }
    }

    /// Save part of the project view (ADEV-766): shows it at once, sends only `patch` as the core's
    /// `view` patch so the rows are left alone, and drops the patch if the save fails. One save at a
    /// time per project, in the order the changes were made.
    private func saveView(_ patch: SortFilterPatch, projectId: String) async {
        let id = UUID()
        pendingPatches[projectId, default: []].append((id, patch))
        showView(projectId)
        if saveFailed == projectId { saveFailed = nil }
        let previous = viewSaves[projectId]
        let generation = self.generation
        let save = _Concurrency.Task {
            await previous?.value
            guard generation == self.generation else { return }
            await self.sendView(patch, id: id, projectId: projectId)
        }
        viewSaves[projectId] = save
        await save.value
    }

    private func sendView(_ patch: SortFilterPatch, id: UUID, projectId: String) async {
        let generation = self.generation
        var command = CoreCommand(kind: "saveProjectBoardRows")
        command.set("projectId", projectId)
        command.set("view", CoreFields(fields: Dictionary(uniqueKeysWithValues: patch.map { field, value in
            (field.rawValue, value.map { CoreValue.value($0) } ?? .null)
        })))
        do {
            let answer = try await run(command)
            guard generation == self.generation else { return }
            viewRevisions[projectId, default: 0] += 1
            pendingPatches[projectId]?.removeAll { $0.id == id }
            if answer.view == nil {
                confirmedViews[projectId] = (confirmedViews[projectId] ?? ProjectView()).applying(patch)
            }
            keep(answer, askedAt: viewRevisions[projectId])
        } catch {
            AppLog.debug("❌ [ProjectBoardRows] view save failed: \((error as NSError).localizedDescription)")
            guard generation == self.generation else { return }
            pendingPatches[projectId]?.removeAll { $0.id == id }
            showView(projectId)
            saveFailed = projectId
        }
    }

    /// Keep the core's answer, and its view when it has one. An answer asked for before a view save
    /// finished (`askedAt`) may not know that change, so its view is left out.
    private func keep(_ answer: Answer, askedAt revision: Int?) {
        answers[answer.projectId] = answer
        if let view = answer.view, revision == viewRevisions[answer.projectId] {
            confirmedViews[answer.projectId] = view
        }
        showView(answer.projectId)
    }

    /// Draw the confirmed view with the changes still being saved over it.
    private func showView(_ projectId: String) {
        let pending = pendingPatches[projectId] ?? []
        guard confirmedViews[projectId] != nil || !pending.isEmpty else {
            views.removeValue(forKey: projectId)
            return
        }
        views[projectId] = pending.reduce(confirmedViews[projectId] ?? ProjectView()) { $0.applying($1.patch) }
    }

    /// Forget everything — on sign-out.
    func clear() {
        answers = [:]
        views = [:]
        confirmedViews = [:]
        pendingPatches = [:]
        viewSaves = [:]
        generation += 1
        saveFailed = nil
    }
}

/// The fields of a project view that are not a form's.
nonisolated extension SortFilterField {
    static let viewMode = Self(rawValue: "viewMode")
    static let defaultListId = Self(rawValue: "defaultListId")

    /// Whether it narrows the view, by the server's naming.
    var isFilter: Bool { rawValue.hasPrefix("filter") }
}
