//  ProjectViewMode.swift
//  The project view's list/board switch (ADEV-751; spec astrid-web `docs/specs/PROJECT_VIEW.md`):
//  the one every list has, no new view control. A phone opens a project in list view (spec
//  decision 4). Kept per project on this device, beside the sort, until the server holds a person's
//  project view (web ADEV-710).

import Foundation

enum ProjectViewMode {
    static let list = "list"
    static let board = "board"

    private static func key(_ projectId: String) -> String { "projectView.mode.\(projectId)" }

    static func saved(projectId: String, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: key(projectId)) == board ? board : list
    }

    static func save(_ mode: String, projectId: String, defaults: UserDefaults = .standard) {
        if mode == board {
            defaults.set(board, forKey: key(projectId))
        } else {
            defaults.removeObject(forKey: key(projectId))
        }
    }
}
