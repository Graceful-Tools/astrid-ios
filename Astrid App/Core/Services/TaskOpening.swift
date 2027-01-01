//  TaskOpening.swift
//  Open one task, or one list's messages, by its id, from anywhere, on either app: a system
//  notification, or a row in the sidebar's bell (ADEV-1407, ADEV-1704).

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

@MainActor
enum MessagesOpening {
    /// Is this one of the person's lists, with messages for them?
    static func isPossible(listId: String, lists: [TaskList], userId: String?) -> Bool {
        lists.contains { $0.id == listId && $0.isVirtual != true && ListPermissions.hasMessages($0, userId: userId) }
    }

    static func open(listId: String) {
        #if os(macOS)
        MacAppModel.shared.openMessages(listId: listId)
        #else
        ListPresenter.shared.showMessages(listId: listId)
        #endif
    }
}

extension NotificationSubject {
    /// A chat with no list, or a list this person no longer has, opens nothing.
    @MainActor func open() {
        switch self {
        case .task(let id):
            TaskOpening.open(taskId: id)
        case .chat(_, let listId):
            if let listId, MessagesOpening.isPossible(listId: listId, lists: ListService.shared.lists,
                                                      userId: AuthManager.shared.userId) {
                MessagesOpening.open(listId: listId)
            }
        }
    }
}
