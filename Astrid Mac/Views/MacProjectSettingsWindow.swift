//  MacProjectSettingsWindow.swift
//  Astrid for Mac — Project settings in tabs, Members then Admin (ADEV-1679), from a gear in the title
//  bar where a list has its own. iPhone and iPad's is `ProjectSettingsSheet`; both draw the same tabs.
//
//  The gear shows only while `project_members` is on (`ProjectSettings.showsMacGear`).

#if os(macOS)
import SwiftUI

struct MacProjectSettingsWindow: View {
    let project: Project
    /// The reader left the project or deleted it, so the board behind this has nothing to show.
    var onGone: () -> Void
    /// Given by a test; otherwise the flag's answer.
    private let showsPeople: Bool?
    @Environment(\.dismiss) private var dismiss
    @State private var tab: ProjectSettings.Tab
    @ThemedPalette private var palette

    init(project: Project, initialTab: ProjectSettings.Tab = .members, showsPeople: Bool? = nil,
         onGone: @escaping () -> Void = {}) {
        self.project = project
        self.onGone = onGone
        self.showsPeople = showsPeople
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        content
            .frame(width: MacSettingsLayout.windowSize.width, height: MacSettingsLayout.windowSize.height)
            .background(palette.bgPrimary)
    }

    /// Everything inside the window's frame.
    var content: some View {
        MacSettingsTabs(
            systemImage: "folder",
            title: NSLocalizedString("project_mode.settings_title", comment: ""), subtitle: project.name,
            tabs: ProjectSettings.tabs(showsPeople: showsPeople ?? ProjectPeople.isOffered).map {
                ($0, NSLocalizedString($0.titleKey, comment: ""))
            },
            selection: $tab, stripIdentifier: "projectSettings.tabs", onDone: { dismiss() }) {
            switch tab {
            case .members: ProjectMembersTab(project: project, onLeft: gone)
            case .admin: ProjectAdminTab(project: project, onDeleted: gone)
            }
        }
    }

    private func gone() {
        dismiss()
        onGone()
    }
}

/// The gear that opens it, drawn as a list's is (`MacListSettingsButton`).
struct MacProjectSettingsButton: View {
    let projectId: String
    var onGone: () -> Void = {}
    @ObservedObject private var projectService = ProjectService.shared
    @ObservedObject private var featureFlags = FeatureFlagService.shared
    @State private var isPresented = false

    var body: some View {
        let project = projectService.projects.first { $0.id == projectId }
        if let project, ProjectSettings.showsMacGear(project: project, offered: ListProjectControl.isOffered,
                                                     showsPeople: ProjectPeople.isOffered) {
            Button { isPresented.toggle() } label: {
                Label(NSLocalizedString("project_mode.settings_title", comment: ""),
                      systemImage: MacListSettingsButton.symbol)
                    .foregroundStyle(.primary)
            }
            .help(NSLocalizedString("project_mode.settings_title", comment: ""))
            .accessibilityIdentifier("projectView.settings")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                MacProjectSettingsWindow(project: project, onGone: onGone)
            }
        }
    }
}
#endif
