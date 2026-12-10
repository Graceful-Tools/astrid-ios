//  MacProjectViewPlan.swift
//  Astrid for Mac — which arrangement a project opens in (ADEV-764; spec astrid-web
//  `docs/specs/PROJECT_VIEW.md`). A wide screen opens a project as a board sorted by List, its lanes,
//  so the Mac looks as it always has. List view and the other sorts come through the same switch
//  and sort a list has, saved on the server with the person's project view (ADEV-766).
//
//  Board view with a sort other than List (one flat board on the project's columns) is not built on
//  the Mac yet, so board view stays the lanes whatever sort is saved.

import Foundation

enum MacProjectViewPlan: Equatable {
    /// Board view sorted by List: one lane per list (`MacProjectBoardView`'s rows).
    case lanes
    /// List view in this sort ("auto" for the automatic sort); `list` groups it by list.
    case list(sortBy: String)

    static func plan(savedMode: String?, savedSort: String?) -> MacProjectViewPlan {
        guard savedMode == ProjectViewMode.list else { return .lanes }
        return .list(sortBy: menuSort(savedSort: savedSort))
    }

    /// The sort the menu shows: the saved one, or List, the wide default (core `default_sort`).
    static func menuSort(savedSort: String?) -> String {
        savedSort ?? ProjectViewRule.listSort
    }
}
