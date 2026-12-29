//  ProjectViewSort.swift
//  The project view's automatic sort (ADEV-711). Which sorts a project offers is the core's
//  `projectViewFilterOptions` (ADEV-1440, `ListSortFilterChoices.projectChoices`): a list's, plus
//  List, which groups by list. The person's choice is saved on the server with the board rows
//  (ADEV-766): `ProjectBoardRowsService.sortBy` / `saveSort`.

import Foundation

enum ProjectViewSort {
    /// The automatic sort; saved as chosen, and read as the core's phone default.
    static let automatic = "auto"
}
