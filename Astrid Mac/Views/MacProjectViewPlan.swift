//  MacProjectViewPlan.swift
//  Astrid for Mac — which arrangement a project opens in (ADEV-764; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`). A wide screen opens a project as a board sorted by List, its lanes,
//  so the Mac looks as it always has. List view and the other sorts come through the same switch
//  and sort a list has, saved on the server with the person's project view (ADEV-766).
//
//  Board view with a sort other than List is one flat board on the project's columns, as on iPhone
//  and iPad (ADEV-788, ADEV-751): `MacProjectFlatBoardView`.

import Foundation

enum MacProjectViewPlan: Equatable {
    /// Board view sorted by List: one lane per list (`MacProjectBoardView`'s rows).
    case lanes
    /// List view in this sort ("auto" for the automatic sort); `list` groups it by list.
    case list(sortBy: String)
    /// Board view in a sort other than List: one board on the project's columns (ADEV-788).
    case board(sortBy: String)

    static func plan(savedMode: String?, savedSort: String?) -> MacProjectViewPlan {
        let sort = menuSort(savedSort: savedSort)
        if savedMode == ProjectViewMode.list { return .list(sortBy: sort) }
        return sort == ProjectViewRule.listSort ? .lanes : .board(sortBy: sort)
    }

    /// The sort the menu shows: the saved one, or List, the wide default (core `default_sort`).
    static func menuSort(savedSort: String?) -> String {
        savedSort ?? ProjectViewRule.listSort
    }

    /// The List View / Board View switch's position.
    var viewMode: String {
        if case .list = self { return ProjectViewMode.list }
        return ProjectViewMode.board
    }

    // MARK: Adding a task (ADEV-828)

    /// List view adds with the list column's bar (`MacQuickAddBar`). The boards add under each
    /// column instead (`addsUnderColumns`), so neither draws one.
    var showsAddBar: Bool {
        if case .list = self { return true }
        return false
    }

    /// Both boards add a task from the foot of a column, as a list's board does: the lanes through
    /// each row's own board, the flat board into the list the core picks (ADEV-828, reopened —
    /// it had no add at all).
    var addsUnderColumns: Bool { !showsAddBar }

    /// Which columns get the field: all but Done, as on a list's board (ADEV-60): a card is not
    /// born finished.
    static func columnAdds(_ column: ProjectBoardColumn) -> Bool { column.kind != .done }

    /// The bottom, as Jon asked and as iPhone's project composer (ADEV-765). The list column keeps
    /// its own placement (`MacAddTaskBar.placement`, AITD-300).
    static let addBarPlacement: MacAddTaskBar.Placement = .bottom

    /// No "Adding to *List*" menu over the project (ADEV-876, Jon: "It doesn't have extra adde to
    /// which should just be a project settings default"). A new task joins the list the core picks,
    /// the project's default list, as a list's own views draw no such menu.
    static let offersAddToListMenu = false

    /// The project's List/Board switch and its sort sit in the window title bar, where a list has
    /// its picker and sort (ADEV-876), not in a strip over the board.
    static let viewControlsInTitleBar = true

    /// The list a flat board card acts for (its menu's current list, full screen, the assignee
    /// picker's members): the task's first list. A project's task is in at least one of them.
    nonisolated static func cardListId(_ task: Task) -> String { task.listIds?.first ?? "" }

    /// The list a new task joins: the one picked in the bar's menu while it is still one of the
    /// project's rows, else the core's choice (spec rule 7, `projectViewNewTask`). Nil for a
    /// project with no lists, or when the core cannot answer.
    static func newTaskList(projectId: String, picked: String?, rowIds: [String], savedListIds: [String]?,
                            lists: [TaskList], filterInLists: String?, defaultListId: String?) -> TaskList? {
        if let picked, rowIds.contains(picked), let list = lists.first(where: { $0.id == picked }) { return list }
        do {
            let id = try ProjectViewRule.newTaskListId(projectId: projectId, savedListIds: savedListIds,
                                                       lists: lists, filterInLists: filterInLists,
                                                       defaultListId: defaultListId)
            return lists.first { $0.id == id }
        } catch {
            AppLog.debug("❌ [MacProjectViewPlan] projectViewNewTask failed: \(error)")
            return nil
        }
    }

    /// What a drop on the flat board writes (spec rule 6, `ProjectBoardDrop`). The Mac's drop has
    /// no slot, so it lands at the column's end; a flat column has one section and no list, so
    /// that is a status change onto another column and nothing in the card's own (ADEV-788).
    static func drop(_ task: Task, onto column: ProjectViewRule.BoardColumn,
                     in view: ProjectViewRule.View) -> ProjectBoardDrop {
        let from = view.columns.first { $0.tasks.contains { $0.id == task.id } }?.id
        return ProjectBoardDrop.plan(task: task, from: from, onto: column, at: column.tasks.count)
    }
}
