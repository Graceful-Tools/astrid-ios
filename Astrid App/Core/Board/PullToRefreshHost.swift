//  PullToRefreshHost.swift
//  Which scroll view owns pull-to-refresh on the task screen (AITD-670).
//
//  A list refreshes from the page, as it always has. A board must not: a page-level refresh
//  control bounced the column carousel vertically while swiping between columns, so it was
//  switched off in board mode — and the board was left with no pull-to-refresh at all. Each
//  column's own card scroll owns the pull instead, so pulling any column down refreshes the board
//  while the horizontal carousel never sees a refresh control.

enum PullToRefreshHost: Equatable {
    /// The list's page scroll.
    case page
    /// Each board column's vertical card scroll.
    case boardColumns

    static func resolve(showingBoard: Bool) -> PullToRefreshHost {
        showingBoard ? .boardColumns : .page
    }

    /// A project opened from the sidebar (ADEV-935): its board pages columns as a list's does, so
    /// it takes the same answer.
    static func forProject(viewMode: String) -> PullToRefreshHost {
        resolve(showingBoard: viewMode == ProjectViewMode.board)
    }

    var pageIsRefreshable: Bool { self == .page }
    var columnsAreRefreshable: Bool { self == .boardColumns }
}

/// What every pull runs, whether on a list, a list's board or a project (AITD-670, ADEV-935): one
/// action, so the screens cannot drift.
@MainActor
enum PullToRefresh {
    /// A full sync pass, then a nudge to the external sync providers (debounced no-ops when not
    /// connected or nothing is linked). A failed pass is not shown: the cache keeps what it had.
    static func run(includeUserTasks: Bool = false) async {
        try? await SyncManager.shared.performFullSync(includeUserTasks: includeUserTasks)
        nudgeSyncProviders()
    }

    static func nudgeSyncProviders() {
        GitHubSyncService.shared.scheduleSync()
        GoogleTasksSyncService.shared.scheduleSync()
    }
}
