//  MacEmptyState.swift
//  Astrid for Mac — branded empty states (Task 1c3562e9): the Astrid character + a friendly
//  speech bubble, replacing generic system ContentUnavailableViews. Since ADEV-166 it IS iOS's
//  `AstridSpeechBubble`, at the compact density.

#if os(macOS)
import SwiftUI

/// What an empty surface says (testable). An empty list's words are astrid-core's `emptyState`
/// answer, the same iOS and web say (ADEV-958); the Mac's own `mac.empty.*` lines for a list, a
/// filtered list, a search and the chat are gone, and the others say iOS's words.
enum MacEmptyCopy: Equatable {
    /// An empty list, filtered empty or not: `EmptyListCopy`'s words for it.
    case list(String)
    case noListSelected, chatEmpty, searchPrompt, searchNoResults

    var message: String {
        switch self {
        case .list(let words):  return words
        case .noListSelected:   return NSLocalizedString("mac.empty.no_list_selected", comment: "")
        case .chatEmpty:        return NSLocalizedString("chat.empty", comment: "")
        case .searchPrompt:     return NSLocalizedString("tasks.search_tasks_placeholder", comment: "")
        case .searchNoResults:  return NSLocalizedString("messages.no_results", comment: "")
        }
    }
    var detail: String? {
        switch self {
        case .chatEmpty: return NSLocalizedString("chat.empty.hint", comment: "")
        case .searchPrompt: return NSLocalizedString("mac.search_hint", comment: "")
        default: return nil
        }
    }
    /// The open list's words, filtered empty or not, as iOS says them (ADEV-958). The Mac's My
    /// Tasks selection has an id of its own.
    static func list(_ selectedListId: String?, in lists: [TaskList], myTasksId: String) -> MacEmptyCopy {
        .list(EmptyListCopy.taskList(selectedListId: selectedListId == myTasksId ? "my-tasks" : selectedListId,
                                     searchText: "", list: lists.first { $0.id == selectedListId }))
    }

    /// Which empty state, for the UI suite — the copy is localized (AITD-526).
    var identifier: String {
        switch self {
        case .list: return "emptyState.noTasks"
        case .noListSelected: return "emptyState.noListSelected"
        case .chatEmpty: return "emptyState.chatEmpty"
        case .searchPrompt: return "emptyState.searchPrompt"
        case .searchNoResults: return "emptyState.searchNoResults"
        }
    }
}

/// The shared empty state (ADEV-166) at the Mac's density: the same Astrid-and-speech-bubble iOS
/// draws, with smaller art.
struct MacEmptyState: View {
    let copy: MacEmptyCopy

    var body: some View {
        AstridSpeechBubble(message: copy.message, detail: copy.detail, density: .compact,
                           messageIdentifier: copy.identifier)
            .padding(.horizontal, Theme.spacing24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
