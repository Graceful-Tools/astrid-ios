//  MacCollapsibleSidebarSection.swift
//  Astrid for Mac — a sidebar section that hides and shows like a project (ADEV-940): Favorites and
//  Lists. Its heading is the shared `SidebarSectionHeaderToggle`, the one the public sections and
//  iOS draw, and its rows go while it is hidden, remembered per device (`SidebarSectionCollapse`).

#if os(macOS)
import SwiftUI

struct MacCollapsibleSidebarSection<Rows: View>: View {
    let section: SidebarSectionCollapse.Section
    @ObservedObject var collapse: SidebarSectionCollapse
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        Section {
            if !collapse.isHidden(section) {
                rows()
            }
        } header: {
            SidebarSectionHeaderToggle(section: section, collapse: collapse)
        }
    }
}
#endif
