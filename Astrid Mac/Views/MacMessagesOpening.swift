//  MacMessagesOpening.swift
//  Shows a list's messages when something outside the window's own controls asks for them: a chat
//  mention in the bell, or its system notification (ADEV-1704). Beside `MacRootView` rather than in
//  it, so the root stays under its size ceiling.

#if os(macOS)
import SwiftUI

struct MacMessagesOpening: ViewModifier {
    @ObservedObject var appModel: MacAppModel
    @Binding var selectedListId: String?
    @Binding var contentMode: MacRootView.ContentMode
    @Binding var selectedTaskIds: Set<String>
    let windowWidth: CGFloat
    let contentWidth: CGFloat
    let chatColumnHidden: Bool

    func body(content: Content) -> some View {
        content.onChange(of: appModel.requestedMessagesListId) { _, listId in
            guard let listId else { return }
            appModel.requestedMessagesListId = nil
            show(listId)
        }
    }

    private func show(_ listId: String) {
        let projectId = ListService.shared.listsById[listId]?.projectId
        let current = MacViewMode.resolve(requested: contentMode, isRealList: true, projectId: projectId)
        contentMode = MacDetailPresentation.mode(toShowMessagesFrom: current) { mode in
            MacLayout.showsChatColumn(windowWidth: windowWidth, isRealList: true, isBoard: mode == .board,
                                      boardColumnCount: BoardModel.columnCount(listId: listId),
                                      contentWidth: contentWidth, hiddenByUser: chatColumnHidden)
        }
        selectedTaskIds.removeAll()   // the pop-out lies over the chat column
        selectedListId = listId
    }
}
#endif
