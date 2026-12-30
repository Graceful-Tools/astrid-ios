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
    /// The account has never loaded here: under way, or out of reach (ADEV-1326).
    case loading, loadFailed

    var message: String {
        switch self {
        case .loading:          return NSLocalizedString("tasks.loading", comment: "")
        case .loadFailed:       return NSLocalizedString("empty.load_failed", comment: "")
        case .list(let words):  return words
        case .noListSelected:   return NSLocalizedString("mac.empty.no_list_selected", comment: "")
        case .chatEmpty:        return NSLocalizedString("chat.empty", comment: "")
        case .searchPrompt:     return NSLocalizedString("tasks.search_tasks_placeholder", comment: "")
        case .searchNoResults:  return EmptyListCopy.searchFoundNothing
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
    /// Tasks selection has an id of its own. `list` is the open list, a public one being browsed
    /// included; `canAdd` is the add bar's gate (ADEV-1535).
    static func list(_ selectedListId: String?, list: TaskList?, myTasksId: String, canAdd: Bool,
                     filtered: Bool = false) -> MacEmptyCopy {
        .list(EmptyListCopy.taskList(selectedListId: selectedListId == myTasksId ? "my-tasks" : selectedListId,
                                     searchText: "", list: list, canAdd: canAdd, filtered: filtered))
    }

    /// Which empty state, for the UI suite — the copy is localized (AITD-526).
    var identifier: String {
        switch self {
        case .list: return "emptyState.noTasks"
        case .noListSelected: return "emptyState.noListSelected"
        case .chatEmpty: return "emptyState.chatEmpty"
        case .searchPrompt: return "emptyState.searchPrompt"
        case .searchNoResults: return "emptyState.searchNoResults"
        case .loading: return "emptyState.loading"
        case .loadFailed: return "emptyState.loadFailed"
        }
    }
}

/// The shared empty state (ADEV-166) at the Mac's density: the same Astrid-and-speech-bubble iOS
/// draws, with smaller art.
struct MacEmptyState: View {
    let copy: MacEmptyCopy
    /// Draws Retry under the bubble.
    var onRetry: (() -> Void)?

    var body: some View {
        VStack(spacing: Theme.spacing16) {
            AstridSpeechBubble(message: copy.message, detail: copy.detail, density: .compact,
                               messageIdentifier: copy.identifier)
                .fixedSize(horizontal: false, vertical: onRetry != nil)  // keeps Retry by the bubble
            if let onRetry {
                Button(NSLocalizedString("actions.retry", comment: ""), action: onRetry)
                    .accessibilityIdentifier("emptyState.retry")
            }
        }
        .padding(.horizontal, Theme.spacing24)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The task list with no rows: the list's own words, or that it is loading or could not load
/// (ADEV-1326). iOS's twin is `TaskListEmptyState`.
struct MacTaskListEmptyState: View {
    let copy: MacEmptyCopy
    /// Loads a public list again whose own load failed; nil for every other list, which follows
    /// the account's first load.
    var reloadPublicList: (() async -> Void)?

    @ObservedObject private var sync = SyncManager.shared
    @ObservedObject private var connection = ConnectionModeManager.shared  // no account: nothing to load

    private var state: FirstLoad { reloadPublicList == nil ? sync.firstLoad : .failed }

    var body: some View {
        content.task(id: state) { if reloadPublicList == nil { await sync.watchFirstLoad() } }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .done: MacEmptyState(copy: copy)
        case .loading: MacEmptyState(copy: .loading)
        case .failed: MacEmptyState(copy: .loadFailed, onRetry: retry)
        }
    }

    private func retry() {
        _Concurrency.Task {
            if let reloadPublicList { await reloadPublicList() } else {
                try? await sync.performFullSync(includeUserTasks: true)
            }
        }
    }
}
#endif
