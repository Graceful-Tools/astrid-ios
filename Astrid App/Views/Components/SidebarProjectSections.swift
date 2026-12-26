//  SidebarProjectSections.swift
//  The sidebar's Projects sections (ADEV-170), on iOS and the Mac. Each project is its own section,
//  headed by its name, its lists the section's rows, hidden while the project is collapsed
//  (ADEV-47/51/57). The sections, the header's name and its chevron are drawn here once; what a
//  header DOES — open the board on the Mac, the context menu, sheets, drops — stays with each
//  platform's `SidebarProjectsSection` / `MacProjectsSidebarSection`.

import SwiftUI

/// One `Section` per project entry (the core's `SidebarProjects` rule), its visible lists as rows.
struct SidebarProjectSections<Header: View, ListRow: View>: View {
    let entries: [SidebarProjectEntry]
    @ObservedObject var collapse: SidebarProjectCollapse
    @ViewBuilder let header: (Project, String) -> Header
    @ViewBuilder let listRow: (TaskList) -> ListRow

    var body: some View {
        ForEach(entries) { entry in
            Section {
                ForEach(collapse.visibleLists(entry.lists, in: entry.project.id)) { list in
                    listRow(list)
                }
            } header: {
                header(entry.project, entry.name)
            }
        }
    }
}

/// A project header's name: one line, pushed to the leading edge.
struct SidebarProjectHeaderTitle: View {
    let name: String

    var body: some View {
        HStack {
            Text(verbatim: name).lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// A public section's heading (ADEV-890, core D79), and Favorites' and Lists' (ADEV-940): the whole header is the hide/show button. It
/// sits in the Section's `header:` slot and so takes the header font Favorites and projects get,
/// and, like a project's (ADEV-940), its name comes first and the chevron after it, pointing down
/// while the rows show.
struct SidebarSectionHeaderToggle: View {
    let section: SidebarSectionCollapse.Section
    @ObservedObject var collapse: SidebarSectionCollapse
    @ThemedPalette private var palette

    var body: some View {
        let expanded = !collapse.isHidden(section)
        Button {
            withAnimation { collapse.toggle(section) }
        } label: {
            HStack {
                SidebarProjectHeaderTitle(name: section.title)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .foregroundStyle(palette.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        // Plain, as a project's name is: a borderless button took the accent tint and, with Button
        // Shapes on, an underline (ADEV-940, reopened).
        .buttonStyle(.plain)
        #if os(macOS)
        .help(collapse.toggleLabel(for: section))
        #endif
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(collapse.toggleLabel(for: section))
        .accessibilityValue(collapse.toggleValue(for: section))
        .accessibilityIdentifier("sidebar.section.toggle.\(section.rawValue)")
    }
}

/// Hide or show a project's lists (ADEV-57): the chevron, pointing down while expanded.
struct SidebarProjectCollapseToggle: View {
    let projectId: String
    let name: String
    @ObservedObject var collapse: SidebarProjectCollapse
    @ThemedPalette private var palette

    /// A fingertip on iPhone and iPad, a pointer's on the Mac.
    #if os(macOS)
    private static let hitTarget = Theme.spacing24
    #else
    private static let hitTarget = AstridTokens.Size.Comfortable.hitTarget
    #endif

    var body: some View {
        // A miss opens the project, so the button is bigger than its chevron (ADEV-1267). It lies
        // over a hidden one, which alone takes room, so the header's height and the chevron's place
        // stay. A larger content shape is not enough: a button takes no tap outside its own frame.
        chevron.hidden().overlay { button }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .imageScale(.small)
            .rotationEffect(.degrees(collapse.isCollapsed(projectId) ? 0 : 90))
            .foregroundStyle(palette.textSecondary)
    }

    private var button: some View {
        Button {
            withAnimation { collapse.toggle(projectId) }
        } label: {
            chevron
                .frame(width: Self.hitTarget, height: Self.hitTarget)
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(.plain)
        .help(collapse.toggleLabel(for: projectId, name: name))
        #else
        .buttonStyle(.borderless)
        #endif
        .accessibilityLabel(collapse.toggleLabel(for: projectId, name: name))
        .accessibilityIdentifier("sidebar.project.toggle.\(projectId)")
    }
}
