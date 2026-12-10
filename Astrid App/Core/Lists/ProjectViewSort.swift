//  ProjectViewSort.swift
//  The sorts a project view offers (ADEV-711): a list's, less Manual (a project stores no order of
//  its own, spec rule 6), plus List, which groups by list. The person's choice is saved on the server
//  with the board rows (ADEV-766): `ProjectBoardRowsService.sortBy` / `saveSort`.

import Foundation

enum ProjectViewSort {
    struct Option: Equatable {
        let value: String
        let labelKey: String
    }

    /// The automatic sort; stored as nothing, which is the core's phone default.
    static let automatic = "auto"

    static let options: [Option] = [
        Option(value: automatic, labelKey: "lists.auto"),
        Option(value: ProjectViewRule.listSort, labelKey: "projects.sort_list"),
        Option(value: "when", labelKey: "lists.due_date"),
        Option(value: "priority", labelKey: "tasks.priority"),
        Option(value: "createdAt", labelKey: "lists.created_date"),
        Option(value: "completedAt", labelKey: "lists.recently_completed"),
    ]
}
