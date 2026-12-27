import AstridCore
import Foundation

/// Which board column a task sits in, for the status pill on a LIST row (AITD-613).
///
/// Jon: "In list view, add board status as a pill on the row with date and other lists" — red
/// for Inbox, yellow for Waiting, green for Ready, another green for Doing, blue for Done. Never
/// on a board card: there the column header already says it.
///
/// The answer is core's `boardStatus` rule (ADEV-955): completed is Done, no role is Inbox,
/// otherwise the role, and a board's rename of a column (`Project.customStates`) wins over the
/// built-in name. This type only says a built-in column in this app's words. A row asks it while
/// it draws, so the request carries only what the rule reads: the task's role, completion and
/// lists, the lists named by the task or the view, and those lists' boards — a few hundred bytes,
/// whatever the account holds.
///
/// Shared by iOS `TaskRowView` and Mac `MacTaskRow`, so the two rows cannot disagree.
nonisolated struct TaskBoardStatus: Equatable, Sendable {
    nonisolated enum Kind: String, Equatable, Sendable, Decodable {
        case inbox, ready, doing, waiting, done, custom
    }

    let kind: Kind
    let name: String

    /// Localization key for a built-in column's name.
    static func nameKey(for kind: Kind) -> String? {
        kind == .custom ? nil : "board.status.\(kind.rawValue)"
    }

    /// The pill for `task`, or nil when it is on no board — or sits in a custom column whose name
    /// this client does not have (a raw `custom-…` role is never shown).
    static func of(_ task: Task, lists: [TaskList], projects: [Project]) -> TaskBoardStatus? {
        ask(task, view: nil, viewingListIds: [], lists: lists, projects: projects)
    }

    /// The pill a ROW draws (ADEV-720): only in a list or project view of a board the task is on.
    ///
    /// Jon: "My tasks should NOT show board state for tasks on task rows. Board states should only
    /// show the list / project view the board task is in." `viewingListIds` is the real list the
    /// row is shown in, the same set the row hides from its chips. My Tasks, search, shared and
    /// favorites pass none, so they draw nothing. A list on the same board (`projectId`) counts
    /// as that board's view. A plain list, or another board's list, does not.
    static func inView(_ task: Task, viewingListIds: Set<String>,
                       lists: [TaskList], projects: [Project]) -> TaskBoardStatus? {
        let viewing = viewingListIds.sorted()
        return ask(task, view: View(listIds: viewing, projectId: nil), viewingListIds: viewing,
                   lists: lists, projects: projects)
    }

    /// The pill a row draws in the project view of `projectId` (ADEV-765, spec rule 2): the task's
    /// status when it is on one of the project's lists. Pass the cached task: a project row's
    /// `lists` are the core's chips, which leave out the section's own list.
    static func inProject(_ task: Task, projectId: String,
                          lists: [TaskList], projects: [Project]) -> TaskBoardStatus? {
        ask(task, view: View(listIds: nil, projectId: projectId), viewingListIds: [],
            lists: lists, projects: projects)
    }

    /// The pill a LIST ROW draws, on either app (ADEV-955): the project's answer in a project
    /// view, the list view's otherwise. iOS `TaskRowView` and Mac `MacTaskRow` both ask this, so a
    /// project's list view cannot draw the pill on one platform and not the other, which it did
    /// until the Mac row stopped asking `inView` alone. A board card asks nothing: its column
    /// header already says it.
    ///
    /// A project row's `lists` are the core's chips, which leave out the section's own list, so
    /// the project's answer reads the cached task.
    @MainActor
    static func onRow(_ task: Task, viewingProjectId: String?, viewingListIds: Set<String>,
                      lists: [TaskList], projects: [Project]) -> TaskBoardStatus? {
        if let viewingProjectId {
            return inProject(TaskService.shared.tasksById[task.id] ?? task, projectId: viewingProjectId,
                             lists: lists, projects: projects)
        }
        return inView(task, viewingListIds: viewingListIds, lists: lists, projects: projects)
    }

    // MARK: - Asking core

    private struct View: Encodable {
        let listIds: [String]?
        let projectId: String?
    }

    private struct Request: Encodable {
        let kind = "boardStatus"
        let task: BoardRuleTask
        let lists: [ListStub]
        let projects: [ProjectStub]
        let view: View?
    }

    private struct ListStub: Encodable {
        let id: String
        let name: String
        let projectId: String?
        /// Names the pill for someone outside the project (ADEV-1349); the core prefers a held one.
        let boardStates: [StateStub]?
    }

    private struct StateStub: Encodable {
        let role: String
        let name: String

        init(_ state: ProjectCustomState) {
            role = state.role
            name = state.name
        }
    }

    private struct ProjectStub: Encodable {
        let id: String
        let name: String
        let customStates: [StateStub]
    }

    private struct Answer: Decodable {
        let kind: Kind
        let name: String?
    }

    private static func ask(_ task: Task, view: View?, viewingListIds: [String],
                            lists: [TaskList], projects: [Project]) -> TaskBoardStatus? {
        let wire = BoardRuleTask(task)
        // The rule reads only the lists the task or the view names, and only their boards.
        let named = Set(wire.listIds).union(viewingListIds)
        let heldLists = lists.filter { named.contains($0.id) }
        let boards = Set(heldLists.compactMap(\.projectId))
        let request = Request(
            task: wire,
            lists: heldLists.map { list in
                ListStub(id: list.id, name: list.name, projectId: list.projectId,
                         boardStates: list.boardStates?.map(StateStub.init))
            },
            projects: projects.filter { boards.contains($0.id) }.map { project in
                ProjectStub(id: project.id, name: project.name,
                            customStates: (project.customStates ?? []).map(StateStub.init))
            },
            view: view)
        // `try?` flattens: nil is both "draws none" and a core that could not answer.
        guard let answer = try? CoreRules.ask(request, as: Answer?.self) else { return nil }
        if let name = answer.name, !name.isEmpty { return TaskBoardStatus(kind: answer.kind, name: name) }
        guard let key = nameKey(for: answer.kind) else { return nil }
        return TaskBoardStatus(kind: answer.kind, name: NSLocalizedString(key, comment: ""))
    }
}

/// The fields of a task the board rules read (`taskAttention`, `boardStatus`), in the API wire
/// shape. A card or row asks while it draws, so it sends these rather than the whole task.
nonisolated struct BoardRuleTask: Encodable, Sendable {
    let id: String
    let title: String
    let completed: Bool
    let statusRole: String?
    let attentionReason: String?
    let attentionAt: Date?
    let listIds: [String]

    init(_ task: Task) {
        id = task.id
        title = task.title
        completed = task.completed
        statusRole = task.statusRole
        attentionReason = task.attentionReason
        attentionAt = task.attentionAt
        // `lists` then `listIds`, first seen first (`taskListMembershipIdsInOrder`, which is
        // main-actor; this is read from nonisolated rules).
        var ids: [String] = []
        for id in (task.lists?.map(\.id) ?? []) + (task.listIds ?? []) where !ids.contains(id) {
            ids.append(id)
        }
        listIds = ids
    }
}
