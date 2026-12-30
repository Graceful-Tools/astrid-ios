import AstridCore
import Foundation

/// What an empty list or project says, on iOS and the Mac — astrid-core's `emptyState` rule
/// (core ADEV-945, Apple ADEV-958). This file only says what the surface is; which words that
/// earns is the core's call, the same one web makes. It replaced the Swift rule
/// `EmptyStateMessage.decide`, the Mac's own `mac.empty.*` lines and the project view's bare
/// `projects.view_empty`.
///
/// `canAdd` is the gate that decides whether the surface draws its add box (`ComposerRule.mayAdd`):
/// somebody who may not add a task is not asked for one (ADEV-1535). It has no default, so a new
/// surface has to say.
///
/// `filtered` is a surface that has tasks, every one of them hidden by its filters (ADEV-1520):
/// `ListRowsModel.filtersHideEverything` for a list, `ProjectViewRule.filtersHideEverything` for a
/// project. A list with no tasks at all is not filtered, whatever its filters are.
///
/// Search with nothing typed yet is not the rule's: it prompts for a search.
enum EmptyListCopy {
    /// The words for the task list: a search, else the open list (`list` nil while it loads).
    static func taskList(selectedListId: String?, searchText: String, list: TaskList?, canAdd: Bool,
                         featured: Bool = false, filtered: Bool = false) -> String {
        if selectedListId == "search", searchText.isEmpty {
            return NSLocalizedString("tasks.search_tasks_placeholder", comment: "")
        }
        if !searchText.isEmpty { return searchFoundNothing }
        return text(request(for: list, selectedListId: selectedListId, featured: featured, canAdd: canAdd,
                            filtered: filtered))
    }

    /// The words for a typed search with no results.
    static var searchFoundNothing: String { text(EmptyStateRequest(surface: .list, filtered: true)) }

    /// The words for a project with nothing to show. Its lists are the domain lists it holds; a
    /// project not loaded yet counts as one, so it never claims to have no lists.
    static func project(_ project: Project?, canAdd: Bool, filtered: Bool = false) -> String {
        text(projectRequest(project, canAdd: canAdd, filtered: filtered))
    }

    static func projectRequest(_ project: Project?, canAdd: Bool, filtered: Bool = false) -> EmptyStateRequest {
        let listCount = project?.lists.map { $0.filter(\.isDomainList).count } ?? 1
        return EmptyStateRequest(surface: .project, listCount: listCount, canAdd: canAdd, filtered: filtered)
    }

    /// What the rule is told about a list.
    static func request(for list: TaskList?, selectedListId: String?, featured: Bool = false,
                        canAdd: Bool, filtered: Bool = false) -> EmptyStateRequest {
        if selectedListId == "my-tasks" {
            return EmptyStateRequest(surface: .list, system: .myTasks, canAdd: canAdd, filtered: filtered)
        }
        guard let list else { return EmptyStateRequest(surface: .list, canAdd: canAdd, filtered: filtered) }
        if list.isVirtual == true {
            // A saved view of no system kind has no line of its own, and no name to say either.
            return EmptyStateRequest(surface: .list, system: system(list.virtualListType), featured: featured,
                                     canAdd: canAdd, filtered: filtered)
        }
        return EmptyStateRequest(surface: .list, public: list.privacy == .PUBLIC,
                                 memberCount: memberCount(of: list), featured: featured,
                                 listName: list.name, canAdd: canAdd, filtered: filtered)
    }

    /// The core's answer, said. A core that cannot answer says the plainest line.
    static func text(_ request: EmptyStateRequest) -> String {
        guard let answer = try? CoreRules.emptyState(request) else {
            return NSLocalizedString("empty.default_no_name", comment: "")
        }
        let format = NSLocalizedString(answer.messageKey, comment: "")
        guard let name = answer.listName else { return format }
        return String(format: format, name)
    }

    /// Which system list a saved view is; nil for one a person made.
    nonisolated static func system(_ virtualListType: String?) -> EmptyStateRequest.SystemList? {
        switch virtualListType {
        case "my-tasks": return .myTasks
        case "today": return .today
        case "assigned": return .assigned
        case "not-in-list": return .notInList
        default: return nil
        }
    }

    /// People on the list, the owner included. A list the server calls shared counts as more
    /// than one even when a minimal response left its members out.
    private static func memberCount(of list: TaskList) -> Int {
        var ids = Set((list.listMembers ?? []).map(\.userId))
        if let owner = list.ownerId ?? list.owner?.id { ids.insert(owner) }
        let count = max(ids.count, 1)
        return list.privacy == .SHARED ? max(count, 2) : count
    }
}
