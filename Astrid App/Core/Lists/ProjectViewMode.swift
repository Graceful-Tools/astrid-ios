//  ProjectViewMode.swift
//  The project view's list/board switch (ADEV-751; spec astrid-web `docs/specs/PROJECT_VIEW.md`):
//  the one every list has, no new view control. A phone opens a project in list view (spec
//  decision 4). The person's choice is saved on the server with the board rows (ADEV-766):
//  `ProjectBoardRowsService.viewMode` / `saveViewMode`.

import Foundation

enum ProjectViewMode {
    static let list = "list"
    static let board = "board"
}
