//  ProjectViewRule.swift
//  A project opens like a list of its lists' tasks (ADEV-711; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`, core ADEV-709).
//
//  The arrangement is the core's `projectView` rule: which tasks, each once; the sort and filters
//  in force (a phone's default is list view with the automatic sort); whether they are grouped by
//  list ("List" sort); and, for each row, the lists to draw as chips — every list the task is in
//  that the viewer can see, the project's first, a section's own list left out. This file only
//  turns that answer into the rows the app draws.

import AstridCore
import Foundation

enum ProjectViewRule {
    /// The sort that groups by list, offered only in a project view.
    static let listSort = "list"

    /// The sidebar's selection for a project. No list id has this shape, so a list and a project
    /// can share the one selection the sidebar already has.
    private static let selectionPrefix = "project:"

    static func selectionId(for projectId: String) -> String { selectionPrefix + projectId }

    static func projectId(fromSelection selection: String?) -> String? {
        guard let selection, selection.hasPrefix(selectionPrefix) else { return nil }
        let id = String(selection.dropFirst(selectionPrefix.count))
        return id.isEmpty ? nil : id
    }

    /// One section of the view: a list's tasks when sorted by List, else every task.
    struct Section: Identifiable, Equatable {
        /// The section's list; nil for the one section of a flat view.
        let listId: String?
        let title: String?
        /// The rows, each carrying the core's chips as its `lists`, in the core's order.
        let tasks: [Task]

        var id: String { listId ?? "all" }
    }

    /// One column of the board view (ADEV-751): the project's column, holding its cards in one
    /// section, or one section per list when sorted by List.
    struct BoardColumn: Identifiable, Equatable {
        let column: ProjectBoardColumn
        let sections: [Section]

        var id: String { column.id }
        /// Every card, sections in order.
        var tasks: [Task] { sections.flatMap(\.tasks) }
    }

    struct View: Equatable {
        let viewMode: String
        let sortBy: String?
        let grouped: Bool
        let sections: [Section]
        /// The board view's columns, in board order (ADEV-751).
        let columns: [BoardColumn]
        /// Where a task added with no section goes.
        let defaultListId: String?
    }

    /// Ask the core for the project view. `lists` are the lists the viewer can see; `tasks` the
    /// cached tasks (the core keeps the project's).
    static func build(projectId: String, savedListIds: [String]?, lists: [TaskList], tasks: [Task],
                      view: TaskList?, viewMode: String? = nil, defaultListId: String? = nil,
                      customStates: [ProjectCustomState]?,
                      currentUserId: String?, wide: Bool, now: Date,
                      timeZone: TimeZone = .current) throws -> View {
        let request = Request(projectId: projectId, savedListIds: savedListIds, lists: lists,
                              tasks: tasks, view: view, viewMode: viewMode, defaultListId: defaultListId,
                              customStates: customStates,
                              currentUserId: currentUserId, wide: wide, now: now,
                              utcOffsetMinutes: timeZone.secondsFromGMT(for: now) / 60)
        let answer = try CoreRules.ask(request, as: Answer.self)
        return arrange(answer, lists: lists, tasks: tasks)
    }

    /// The person's saved project view in a list's shape, which is how the core reads its sort and
    /// filters (ADEV-1440). `sortBy` is the sort in force on this screen.
    static func savedView(_ saved: ProjectBoardRowsService.ProjectView?, sortBy: String?) -> TaskList {
        var view = TaskList(id: "project-view", name: "")
        for (field, value) in saved?.fields ?? [:] { view[field] = value }
        view.sortBy = sortBy
        return view
    }

    /// Which of `listId`'s top-level tasks the project's filters keep on its lane (ADEV-1440), or
    /// nil when no filter is on, or the core could not answer: the lane draws every card. A lane's
    /// cards are the core's `projectBoardRow`, which takes no view, so the same core's `projectView`
    /// says which of them stay. Done and its period are the lane's own, so completion is not asked.
    static func laneKeeps(projectId: String, listId: String, view: TaskList, lists: [TaskList],
                          tasks: [Task], currentUserId: String?, now: Date) -> Set<String>? {
        guard ListViewFilters.hidesTasksOnBoard(view) else { return nil }
        var filters = view
        filters.sortBy = "auto"
        filters.filterCompletion = "all"
        do {
            let answer = try build(
                projectId: projectId, savedListIds: [listId], lists: lists,
                tasks: tasks.filter { taskListMembershipIdsInOrder($0).contains(listId) },
                view: filters, viewMode: ProjectViewMode.list, customStates: nil,
                currentUserId: currentUserId, wide: true, now: now)
            return Set(answer.sections.flatMap(\.tasks).map(\.id))
        } catch {
            AppLog.debug("❌ [ProjectViewRule] a lane's filters failed: \(error)")
            return nil
        }
    }

    /// Whether list view would have tasks with `view`'s filters off, asked when it has none with them
    /// on: the project is filtered, not empty (ADEV-1520).
    static func filtersHideEverything(projectId: String, savedListIds: [String]?, view: TaskList, lists: [TaskList],
                                      tasks: [Task], currentUserId: String?, now: Date) -> Bool {
        let open = view.withoutFilters
        guard open != view else { return false }
        func isEmpty(_ view: TaskList) throws -> Bool {
            try build(projectId: projectId, savedListIds: savedListIds, lists: lists, tasks: tasks, view: view,
                      viewMode: ProjectViewMode.list, customStates: nil, currentUserId: currentUserId,
                      wide: true, now: now).sections.allSatisfy { $0.tasks.isEmpty }
        }
        do {
            return try isEmpty(view) && !isEmpty(open)
        } catch {
            AppLog.debug("❌ [ProjectViewRule] filtersHideEverything failed: \(error)")
            return false
        }
    }

    /// Where a new task goes (spec rule 7, ADEV-765): the section it was added in, else the one list
    /// the view is filtered to (`list:<id>`), else the person's default list while it is still one
    /// of the project's, else the first. The core's `projectViewNewTask` decides; nil for a project
    /// with no lists.
    static func newTaskListId(projectId: String, savedListIds: [String]?, lists: [TaskList],
                              groupListId: String? = nil, filterInLists: String? = nil,
                              defaultListId: String?) throws -> String? {
        try newTask(projectId: projectId, savedListIds: savedListIds, lists: lists,
                    groupListId: groupListId, filterInLists: filterInLists,
                    defaultListId: defaultListId).listId
    }

    /// The project's quick add (ADEV-933, core ADEV-930, CONTRACTS D78): where a new task goes and
    /// the List row its List / Who / Priority sheet offers. `pickedListId` is the row's pick; it wins
    /// over the filter and the default while it is one of the choices, never over a group.
    static func newTask(projectId: String, savedListIds: [String]?, lists: [TaskList],
                        groupListId: String? = nil, pickedListId: String? = nil,
                        filterInLists: String? = nil, defaultListId: String?) throws -> NewTask {
        let request = NewTaskRequest(projectId: projectId, savedListIds: savedListIds, lists: lists,
                                     groupListId: groupListId, pickedListId: pickedListId,
                                     filterInLists: filterInLists, defaultListId: defaultListId)
        return try CoreRules.ask(request, as: NewTask.self)
    }

    struct NewTaskRequest: Encodable {
        let kind = "projectViewNewTask"
        let projectId: String
        let savedListIds: [String]?
        let lists: [TaskList]
        let groupListId: String?
        let pickedListId: String?
        let filterInLists: String?
        let defaultListId: String?
    }

    /// The core's answer: the list the task joins, the project's lists in row order, and whether
    /// the List row is drawn (not in a group, not for one list).
    struct NewTask: Decodable, Equatable {
        let listId: String?
        let choices: [String]
        let offersPicker: Bool

        /// The list the task joins, looked up in `lists`.
        func list(in lists: [TaskList]) -> TaskList? { lists.first { $0.id == listId } }

        /// The List row's lists, in the core's order; empty when the row is not drawn.
        func listRow(lists: [TaskList]) -> [TaskList] {
            guard offersPicker else { return [] }
            let byId = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return choices.compactMap { byId[$0] }
        }
    }

    /// The answer as rows: each task looked up, its `lists` replaced by the core's chips.
    static func arrange(_ answer: Answer, lists: [TaskList], tasks: [Task]) -> View {
        let tasksById = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listsById = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Each task looked up, its `lists` replaced by the group's chips.
        func rows(_ ids: [String], of group: Group) -> [Task] {
            ids.compactMap { id -> Task? in
                guard var task = tasksById[id] else { return nil }
                let own = Dictionary((task.lists ?? []).map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
                task.lists = (group.chips[id] ?? []).compactMap { listsById[$0] ?? own[$0] }
                return task
            }
        }
        func title(_ group: Group) -> String? { group.listId.flatMap { listsById[$0]?.name } }
        let sections = answer.groups.map { group in
            Section(listId: group.listId, title: title(group), tasks: rows(group.taskIds, of: group))
        }
        // Every group is on the project's columns, so the first names them. A flat board's column
        // is one section; sorted by List, a section per list that has cards there.
        let columns = (answer.groups.first?.columns ?? []).map { first in
            let sections = answer.groups.compactMap { group -> Section? in
                guard let cards = group.columns.first(where: { $0.id == first.id }) else { return nil }
                return Section(listId: group.listId, title: title(group), tasks: rows(cards.taskIds, of: group))
            }
            return BoardColumn(column: first.column,
                               sections: answer.grouped ? sections.filter { !$0.tasks.isEmpty } : sections)
        }
        return View(viewMode: answer.viewMode, sortBy: answer.sortBy, grouped: answer.grouped,
                    sections: sections, columns: columns, defaultListId: answer.defaultListId)
    }

    struct Request: Encodable {
        let kind = "projectView"
        let projectId: String
        let savedListIds: [String]?
        let lists: [TaskList]
        let tasks: [Task]
        let view: TaskList?
        let viewMode: String?
        let defaultListId: String?
        let customStates: [ProjectCustomState]?
        let currentUserId: String?
        let wide: Bool
        let now: Date
        let utcOffsetMinutes: Int
    }

    struct Answer: Decodable {
        let viewMode: String
        let sortBy: String?
        let grouped: Bool
        let groups: [Group]
        let defaultListId: String?
    }

    struct Group: Decodable {
        let listId: String?
        let taskIds: [String]
        /// The group's cards on the project's columns, in board order.
        let columns: [ColumnCards]
        let chips: [String: [String]]
    }

    /// One column of one group: the column, as the board draws it, and its cards.
    struct ColumnCards: Decodable {
        let id: String
        let name: String
        let description: String
        let kind: ProjectBoardColumnKind
        let taskIds: [String]
        var emptyMessageKey: String?

        var column: ProjectBoardColumn {
            ProjectBoardColumn(id: id, name: name, description: description, kind: kind,
                               emptyMessageKey: emptyMessageKey)
        }
    }
}
