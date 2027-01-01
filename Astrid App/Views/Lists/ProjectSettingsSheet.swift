//  ProjectSettingsSheet.swift
//  iPhone/iPad: Project settings, opened from the gear in the project view's header (ADEV-915),
//  as a list's gear opens List Settings. While `project_members` is on it has astrid-core's tabs for a
//  project, as List Settings has them for a list: Members, Admin, and Project & Agents (ADEV-1679,
//  ADEV-1685). While it is off it is the Admin tab alone, with no strip. The Mac's is
//  `MacProjectSettingsWindow`.

#if os(iOS)
import SwiftUI

struct ProjectSettingsSheet: View {
    let project: Project
    /// Opens a list made here, as the sidebar's New List in Project… does.
    var onListCreated: (TaskList) -> Void = { _ in }
    /// The reader left the project, so the view behind this has nothing to show.
    var onLeft: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @StateObject private var projectService = ProjectService.shared
    @State private var selectedTab = ListSettingsLayout.TabId.membership

    /// The project as the service holds it now, so a rename shows here at once.
    private var current: Project { projectService.projects.first { $0.id == project.id } ?? project }

    var body: some View {
        let showsPeople = ProjectPeople.isOffered
        let tabs = ProjectSettings.tabs(showsPeople: showsPeople, canEdit: SettingsSubject.project(current).canEditSettings)
        return NavigationStack {
            Group {
                if showsPeople {
                    SettingsTabs(tabs: tabs.map {
                        .init(id: $0.id, titleKey: $0.titleKey ?? "", icon: ListSettingsModal.icon(for: $0.id))
                    }, selection: $selectedTab) { id in
                        if let tab = tabs.first(where: { $0.id == id }) { content(tab, hasAdmin: tabs.count > 1) }
                    }
                } else {
                    adminTab(nil)
                }
            }
            .navigationTitle(NSLocalizedString("project_mode.settings_title", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                        .accessibilityIdentifier("projectSettings.done")
                }
            }
        }
        // Tabs open full height, as List Settings does.
        .presentationDetents(showsPeople ? [.large] : [.medium, .large])
        .accessibilityIdentifier("projectSettings.\(project.id)")
    }

    @ViewBuilder private func content(_ tab: ListSettingsLayout.Tab, hasAdmin: Bool) -> some View {
        switch tab.id {
        case ListSettingsLayout.TabId.admin: adminTab(tab)
        case ListSettingsLayout.TabId.projectAgents: ProjectAgentsTab(project: current, tab: tab)
        default:
            ProjectMembersTab(project: current, showsDefaultList: !hasAdmin) {
                dismiss()
                onLeft()
            }
        }
    }

    private func adminTab(_ tab: ListSettingsLayout.Tab?) -> some View {
        ProjectAdminTab(project: current, tab: tab, onListCreated: { list in
            dismiss()
            onListCreated(list)
        }, onDeleted: { dismiss() })
    }
}
#endif
