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

    /// What a drop on the flat board writes (spec rule 6, `ProjectBoardDrop`). The Mac's drop has
    /// no slot, so it lands at the column's end; a flat column has one section and no list, so
    /// that is a status change onto another column and nothing in the card's own (ADEV-788).
    static func drop(_ task: Task, onto column: ProjectViewRule.BoardColumn,
                     in view: ProjectViewRule.View) -> ProjectBoardDrop {
        let from = view.columns.first { $0.tasks.contains { $0.id == task.id } }?.id
        return ProjectBoardDrop.plan(task: task, from: from, onto: column, at: column.tasks.count)
    }
}
