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

    struct View: Equatable {
        let viewMode: String
        let sortBy: String?
        let grouped: Bool
        let sections: [Section]
        /// Where a task added with no section goes.
        let defaultListId: String?
    }

    /// Ask the core for the project view. `lists` are the lists the viewer can see; `tasks` the
    /// cached tasks (the core keeps the project's).
    static func build(projectId: String, savedListIds: [String]?, lists: [TaskList], tasks: [Task],
                      view: TaskList?, customStates: [ProjectCustomState]?, currentUserId: String?,
                      wide: Bool, now: Date, timeZone: TimeZone = .current) throws -> View {
        let request = Request(projectId: projectId, savedListIds: savedListIds, lists: lists,
                              tasks: tasks, view: view, customStates: customStates,
                              currentUserId: currentUserId, wide: wide, now: now,
                              utcOffsetMinutes: timeZone.secondsFromGMT(for: now) / 60)
        let answer = try CoreRules.ask(request, as: Answer.self)
        return arrange(answer, lists: lists, tasks: tasks)
    }

    /// The answer as rows: each task looked up, its `lists` replaced by the core's chips.
    static func arrange(_ answer: Answer, lists: [TaskList], tasks: [Task]) -> View {
        let tasksById = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listsById = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sections = answer.groups.map { group in
            Section(
                listId: group.listId,
                title: group.listId.flatMap { listsById[$0]?.name },
                tasks: group.taskIds.compactMap { id -> Task? in
                    guard var task = tasksById[id] else { return nil }
                    let own = Dictionary((task.lists ?? []).map { ($0.id, $0) },
                                         uniquingKeysWith: { first, _ in first })
                    task.lists = (group.chips[id] ?? []).compactMap { listsById[$0] ?? own[$0] }
                    return task
                })
        }
        return View(viewMode: answer.viewMode, sortBy: answer.sortBy, grouped: answer.grouped,
                    sections: sections, defaultListId: answer.defaultListId)
    }

    struct Request: Encodable {
        let kind = "projectView"
        let projectId: String
        let savedListIds: [String]?
        let lists: [TaskList]
        let tasks: [Task]
        let view: TaskList?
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
        let chips: [String: [String]]
    }
}
