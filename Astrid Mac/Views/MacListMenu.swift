//  MacListMenu.swift
//  Astrid for Mac — a list's settings menu, in ONE place so every surface that draws a list
//  offers the same one (AITD-373).
//
//  It lived inline in `MacRootView`'s sidebar row and nowhere else, which was fine while the
//  sidebar was the only way in. A board has no sidebar row in front of you while you are looking
//  at the columns, and its chrome strip was suppressed outright — so a board offered no route to
//  list settings at all. Two renderers of one menu is how they drift, which is the argument
//  `MacTaskRowMenu` and `MacTaskActions` already make for tasks.
//
//  The permission gating is asked of `ListPermissions`, never restated. That rule is a
//  cross-platform contract with Web (astrid-web `docs/PRODUCT_CONTRACT.md`), and it was written
//  out three separate times before — one of them wrongly — which is the whole reason it is shared.

#if os(macOS)
import SwiftUI

enum MacListMenu {

    /// One entry. `divider` is an item rather than an implicit gap so the order — including
    /// whether a separator is even warranted — is a single testable value.
    enum Item: Equatable, Hashable {
        /// One window with Sort & Filters, Membership and (for admins) Admin — AITD-388.
        /// It replaces the separate `edit` and `sharing` items, which opened two unrelated
        /// sheets and between them still left a plain member no way to see who else was on the
        /// list, or to leave it.
        case listSettings
        case toggleFavorite
        case enableBoard
    }

    /// What this user may do to this list, in order.
    ///
    /// LIST SETTINGS COMES TO EVERY MEMBER (AITD-388), because the window decides for itself which
    /// tabs to show: a plain member gets Sort & Filters and Membership, an admin also gets Admin.
    /// Someone with no role on the list is not offered it, as on iOS (ADEV-955).
    /// It used to be two admin-only items, `edit` and `sharing`, which meant a member had no
    /// route to the roster at all — they could not see who else was on a list they were on, and
    /// could not leave it. Web has always opened its modal for them.
    ///
    /// Favourite is a personal view preference rather than a change to the list.
    ///
    /// DELETE IS NOT HERE (AITD-552: "move the delete quick action to the admin"). A one-click
    /// route to destroying a list — and everyone's work on it — sat beside Favourite in the gear
    /// and the sidebar right-click. It lives in List Settings ▸ Admin now, as on iOS
    /// (`ListAdminTab`'s Danger Zone); `MacListAdminTab.offersDelete` keeps the owner-only rule.
    static func items(for list: TaskList, userId: String?) -> [Item] {
        let canEdit = ListPermissions.canEditSettings(list, userId: userId)
        var items: [Item] = []

        if offersListSettings(for: list, userId: userId) { items.append(.listSettings) }
        items.append(.toggleFavorite)
        if canEdit {
            if MacViewMode.offersEnableBoard(projectId: list.projectId) {
                items.append(.enableBoard)
            }
        }
        return items
    }

    /// Whether List Settings is offered at all, in the sidebar menu and in the gear: to anyone
    /// with a role on the list, as on iOS (`TaskListView.canShowListSettings`, ADEV-955). A
    /// passer-by on a public list or a signed-out user is not offered it.
    static func offersListSettings(for list: TaskList, userId: String?) -> Bool {
        ListPermissions.canOpenSettings(list, userId: userId)
    }

    /// The label names what the click will DO, not the state the list is in.
    static func favoriteLabelKey(isFavorite: Bool) -> String {
        isFavorite ? "mac.remove_favorite" : "lists.favorite"
    }
}

/// The closures a surface supplies. Which items exist is not among them — that is
/// `MacListMenu.items(for:userId:)`, and it is the point of this type.
struct MacListMenuActions {
    var listSettings: () -> Void
    var toggleFavorite: () -> Void
    var enableBoard: () -> Void
}

/// The gear beside the list/board picker in the window toolbar (AITD-373, AITD-522, AITD-552).
/// It OPENS List Settings, as a popover — it is not a menu (AITD-553: "tapping the button should just open the
/// lists settings (shouldn't have this intermediate drop down list)"). The menu it used to show
/// put List Settings first and Favorite / Enable Board under it; those two are in the window now
/// (`MacListSettingsWindow.tab(for:)`). The sidebar's right-click still shows `MacListMenuContent`.
///
/// Here rather than in `MacRootView` because that file is on the AITD-346 ratchet.
struct MacListSettingsButton: View {
    let list: TaskList
    /// Owned by the root view, so the Filters command and the sidebar right-click can open the
    /// same popover from elsewhere.
    @Binding var isPresented: Bool
    var initialTab: MacListSettingsWindow.Tab = .sortFilters
    /// Whether the list is drawn as a board, which ignores the completion filter (ADEV-702).
    var onBoard = false
    var onDelete: (TaskList) -> Void = { _ in }
    @ObservedObject private var listService = ListService.shared
    /// The board-state filter lights the button too (ADEV-969).
    @ObservedObject private var statusFilters = ListStatusFilterStore.shared

    /// A gear, the Mac's settings glyph (AITD-522). It was `slider.horizontal.3`, which beside
    /// the filter button read as a second filter.
    static let symbol = "gearshape"
    /// The same button while the list's filters hide tasks, as a list or a board (ADEV-702):
    /// the filled funnel My Tasks' filter button shows.
    static let filteringSymbol = "line.3.horizontal.decrease.circle.fill"

    /// The glyph for `list` as it stands.
    static func symbol(for list: TaskList, onBoard: Bool, hiddenStatuses: [String] = []) -> String {
        ListViewFilters.hidesTasks(list, onBoard: onBoard, hiddenStatuses: hiddenStatuses) ? filteringSymbol : symbol
    }

    /// A plain button, not a `Menu` (AITD-553).
    static let isMenu = false

    var body: some View {
        let current = listService.lists.first { $0.id == list.id } ?? list
        Button { isPresented.toggle() } label: {
            Label(NSLocalizedString("lists.list_settings", comment: ""),
                  systemImage: Self.symbol(for: current, onBoard: onBoard,
                                           hiddenStatuses: statusFilters.hidden(listId: list.id)))
        }
        .help(NSLocalizedString("lists.list_settings", comment: ""))
        .accessibilityIdentifier("board.listSettings")
        // A popover, so a click outside closes it (AITD-553) — the sheet it was needed Done.
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            MacListSettingsWindow(list: list, initialTab: initialTab, onDelete: onDelete)
        }
    }
}

/// The menu body. Drop it in a `.contextMenu { }` on a sidebar row, or in a `Menu { }` above a
/// board's columns — it renders the same items either way.
struct MacListMenuContent: View {
    let list: TaskList
    let userId: String?
    let actions: MacListMenuActions

    var body: some View {
        ForEach(MacListMenu.items(for: list, userId: userId), id: \.self) { item in
            entry(item)
        }
        // Move to Project ▸ / Remove from Project (AITD-681): the core's moves, when any.
        MacListProjectMenu(list: list)
    }

    @ViewBuilder
    private func entry(_ item: MacListMenu.Item) -> some View {
        switch item {
        case .listSettings:
            Button(NSLocalizedString("lists.list_settings", comment: ""), action: actions.listSettings)

        case .toggleFavorite:
            Button(NSLocalizedString(MacListMenu.favoriteLabelKey(isFavorite: list.isFavorite ?? false),
                                     comment: ""), action: actions.toggleFavorite)

        case .enableBoard:
            Button(NSLocalizedString("mac.enable_board", comment: ""), action: actions.enableBoard)
        }
    }
}
#endif
