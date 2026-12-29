#if os(iOS)
import SwiftUI

/// The task list with no rows: the list's own words, or that it is loading or could not load
/// (ADEV-1326). The Mac's twin is `MacTaskListEmptyState`.
struct TaskListEmptyState: View {
    /// What to say when the list really is empty (`EmptyListCopy`).
    let message: String
    /// How this surface's own load went, when it is not the account's: a featured list, or a
    /// search nobody has typed yet. Nil follows the account's first load.
    var load: FirstLoad?
    let onRefresh: () async -> Void

    @ObservedObject private var sync = SyncManager.shared
    @ObservedObject private var keyboard = KeyboardLayoutObserver.shared
    @ObservedObject private var connection = ConnectionModeManager.shared  // no account: nothing to load

    private var state: FirstLoad { load ?? sync.firstLoad }

    var body: some View {
        ScrollView {
            content
                // Ensure scrollable for pull-to-refresh. Measured to the keyboard's top, the screen's
                // height without one, so search's hint is not behind the keyboard (ADEV-1441).
                .frame(minHeight: max(.zero, keyboard.keyboardTopY - 200))
        }
        .refreshable { await onRefresh() }
        .task(id: state) { if load == nil { await sync.watchFirstLoad() } }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .done:
            EmptyStateView(message: message)
        case .loading:
            EmptyStateView(message: NSLocalizedString("tasks.loading", comment: ""))
        case .failed:
            EmptyStateView(message: NSLocalizedString("empty.load_failed", comment: ""),
                           buttonTitle: NSLocalizedString("actions.retry", comment: ""),
                           buttonAction: { _Concurrency.Task { await onRefresh() } },
                           buttonSymbol: "arrow.clockwise",
                           messageIdentifier: "emptyState.loadFailed")
        }
    }
}
#endif
