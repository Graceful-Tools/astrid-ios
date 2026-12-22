//  CommentAccessButtons.swift
//  Edit and Delete in a comment's context menu, drawn by the iOS and the Mac comment thread alike
//  (ADEV-1045). Which of them appear is astrid-core's `commentAccess`: Edit is the author's alone,
//  Delete is also the task creator's, the assignee's and a list manager's. Each app had its own
//  "only your own" copy, which hid a Delete the server allows.

import SwiftUI

struct CommentAccessButtons: View {
    let comment: Comment
    let taskId: String
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var access: CommentAccess {
        ListPermissions.commentAccess(
            comment, on: TaskService.shared.tasks.first(where: { $0.id == taskId }),
            knownLists: ListService.shared.lists, userId: AuthManager.shared.userId)
    }

    var body: some View {
        let access = access
        #if os(iOS)
        // iOS lists Copy and Reply above these; the Mac menu holds nothing else.
        if access.canEdit || access.canDelete { Divider() }
        #endif
        if access.canEdit {
            Button(action: onEdit) { label("actions.edit", symbol: "pencil") }
        }
        if access.canDelete {
            Button(role: .destructive, action: onDelete) { label("actions.delete", symbol: "trash") }
        }
    }

    @ViewBuilder private func label(_ key: String, symbol: String) -> some View {
        #if os(iOS)
        Label(NSLocalizedString(key, comment: ""), systemImage: symbol)
        #else
        Text(NSLocalizedString(key, comment: ""))
        #endif
    }
}
