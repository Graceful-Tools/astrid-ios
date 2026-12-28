//  TaskOpening.swift
//  Open one task by its id, from anywhere, on either app: a system notification, or a row in the
//  sidebar's bell (ADEV-1407).

import Foundation

@MainActor
enum TaskOpening {
    static func open(taskId: String) {
        #if os(macOS)
        MacAppModel.shared.openTask(listId: nil, taskId: taskId)
        #else
        TaskPresenter.shared.showTask(taskId: taskId)
        #endif
    }
}
