//  ProjectSettingsSheet.swift
//  iPhone/iPad: Project settings, opened from the gear in the project view's header (ADEV-915),
//  as a list's gear opens List Settings. While `project_members` is on it has List Settings' tabs,
//  Members then Admin (ADEV-1679); while it is off it is the Admin tab alone, with no strip.
//  The Mac's is `MacProjectSettingsWindow`.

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
    @State private var selectedTab = ProjectSettings.Tab.members.rawValue

    /// The project as the service holds it now, so a rename shows here at once.
    private var current: Project { projectService.projects.first { $0.id == project.id } ?? project }

    private var tabs: [ProjectSettings.Tab] { ProjectSettings.tabs(showsPeople: ProjectPeople.isOffered) }

    var body: some View {
        NavigationStack {
            Group {
                if tabs.count > 1 {
                    SettingsTabs(tabs: tabs.map {
                        .init(id: $0.rawValue, titleKey: $0.titleKey, icon: ListSettingsModal.icon(for: $0.rawValue))
                    }, selection: $selectedTab) { id in
                        if id == ProjectSettings.Tab.members.rawValue { membersTab } else { adminTab }
                    }
                } else {
                    adminTab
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
        .presentationDetents(tabs.count > 1 ? [.large] : [.medium, .large])
        .accessibilityIdentifier("projectSettings.\(project.id)")
    }

    private var membersTab: some View {
        ProjectMembersTab(project: current) {
            dismiss()
            onLeft()
        }
    }

    private var adminTab: some View {
        ProjectAdminTab(project: current, onListCreated: { list in
            dismiss()
            onListCreated(list)
        }, onDeleted: { dismiss() })
    }
}
#endif
