//  MacPublicListsSidebarSections.swift
//  Astrid for Mac — one of the sidebar's two public sections, below your own lists (dfb037c7).
//
//  Two sections, because the split decides what is offered: collaborative lists you can
//  contribute to, copy-only lists you can read and copy (`PublicListSections`, shared with iOS).
//  Which rows each shows (at most two) and whether "See all" follows are astrid-core's `sidebar`
//  answer, `SidebarSections`, as on iOS (ADEV-1047). Each heading hides and shows its rows and its
//  way into the browser (ADEV-890, core D79), and neither draws while the server's `public_lists`
//  flag is off (web ADEV-884).

#if os(macOS)
import SwiftUI

struct MacPublicListsSidebarSection<ListRow: View, ActionRow: View>: View {
    /// `.publicSharedLists` or `.publicLists`, as the core's order names them.
    let kind: SidebarSections.Kind
    let rows: SidebarSections.PublicRows?
    let enabled: Bool
    @ObservedObject var collapse: SidebarSectionCollapse
    let onSeeAll: () -> Void
    @ViewBuilder let listRow: (TaskList) -> ListRow
    @ViewBuilder let actionRow: (MacSidebarActions.Action) -> ActionRow

    var body: some View {
        // Off on the server: no section and no way into the browser.
        if enabled {
            if kind == .publicSharedLists { collaborativeSection } else { browsableSection }
        }
    }

    /// The core's rows, then a "see all" into the browser when the core says the cap hides
    /// something. Absent entirely when there is nothing to show — an empty header is noise.
    @ViewBuilder private var collaborativeSection: some View {
        if let rows, !rows.lists.isEmpty {
            Section {
                ForEach(collapse.visibleRows(rows.lists, in: .publicSharedLists)) { listRow($0) }
                if rows.seeAll, !collapse.isHidden(.publicSharedLists) {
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
    @ViewBuilder private var browsableSection: some View {
        let actions = ForEach(MacSidebarActions.afterPublicLists, id: \.id) { actionRow($0) }
        if let rows, !rows.lists.isEmpty {
            Section {
                ForEach(collapse.visibleRows(rows.lists, in: .publicLists)) { listRow($0) }
                if !collapse.isHidden(.publicLists) { actions }
            } header: {
                SidebarSectionHeaderToggle(section: .publicLists, collapse: collapse)
            }
        } else {
            Section { actions }
        }
    }
}
#endif
