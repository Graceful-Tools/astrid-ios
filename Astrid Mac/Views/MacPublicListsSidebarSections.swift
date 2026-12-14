//  MacPublicListsSidebarSections.swift
//  Astrid for Mac — the sidebar's two public sections, below your own lists (dfb037c7).
//
//  Two sections, because the split decides what is offered: collaborative lists you can
//  contribute to, copy-only lists you can read and copy (`PublicListSections`, shared with iOS).
//  Each heading hides and shows its rows and its way into the browser (ADEV-890, core D79), and
//  neither draws while the server's `public_lists` flag is off (web ADEV-884).

#if os(macOS)
import SwiftUI

struct MacPublicListsSidebarSections<ListRow: View, ActionRow: View>: View {
    let publicLists: [TaskList]
    let enabled: Bool
    @ObservedObject var collapse: SidebarSectionCollapse
    let onSeeAll: () -> Void
    @ViewBuilder let listRow: (TaskList) -> ListRow
    @ViewBuilder let actionRow: (MacSidebarActions.Action) -> ActionRow

    var body: some View {
        // Off on the server: no section and no way into the browser.
        if enabled {
            let offered = PublicListSections.offered(publicLists, enabled: enabled)
            collaborativeSection(PublicListSections.collaborative(offered))
            browsableSection(PublicListSections.browsable(offered))
        }
    }

    /// Capped rows, then a "see all" into the browser when the cap hides something. Absent
    /// entirely when there is nothing to show — an empty section header is noise.
    @ViewBuilder private func collaborativeSection(_ lists: [TaskList]) -> some View {
        if !lists.isEmpty {
            Section {
                ForEach(collapse.visibleRows(PublicListSections.sidebarRows(lists), in: .publicSharedLists)) { listRow($0) }
                if PublicListSections.hasMore(lists), !collapse.isHidden(.publicSharedLists) {
                    Button(NSLocalizedString("navigation.see_all_collaborative", comment: ""), action: onSeeAll)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                }
            } header: {
                SidebarSectionHeaderToggle(section: .publicSharedLists, collapse: collapse)
            }
        }
    }

    /// The copy-only section, closed by the Public Lists entry (AITD-569). The entry stands in for
    /// "see all" — both opened the same browser — and still shows, unheaded, when no copy-only
    /// list came back, so the browser is always one click away.
    @ViewBuilder private func browsableSection(_ lists: [TaskList]) -> some View {
        let rows = ForEach(MacSidebarActions.afterPublicLists, id: \.id) { actionRow($0) }
        if lists.isEmpty {
            Section { rows }
        } else {
            Section {
                ForEach(collapse.visibleRows(PublicListSections.sidebarRows(lists), in: .publicLists)) { listRow($0) }
                if !collapse.isHidden(.publicLists) { rows }
            } header: {
                SidebarSectionHeaderToggle(section: .publicLists, collapse: collapse)
            }
        }
    }
}
#endif
