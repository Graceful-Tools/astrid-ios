//  ProjectSettingsSheet.swift
//  iPhone/iPad: Project settings, opened from the gear in the project view's header (ADEV-915),
//  as a list's gear opens List Settings. What it shows is `ProjectSettings.sections`; each part
//  reuses the editor that already does it elsewhere: the board-rows editor from List Settings,
//  New List in Project… from the sidebar, Edit project… and Delete project… from Settings ▸ Projects.

#if os(iOS)
import SwiftUI

struct ProjectSettingsSheet: View {
    let project: Project
    /// Opens a list made here, as the sidebar's New List in Project… does.
    var onListCreated: (TaskList) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var boardRows = ProjectBoardRowsService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var projectService = ProjectService.shared
    @ThemedPalette private var palette
    @State private var creatingList = false
    @State private var editing = false
    @State private var confirmingDelete = false

    /// The project as the service holds it now, so a rename shows here at once.
    private var current: Project { projectService.projects.first { $0.id == project.id } ?? project }
    private var userId: String? { AuthManager.shared.userId }

    private var sections: [ProjectSettings.Section] {
        ProjectSettings.sections(
            project: current, userId: userId, offered: ListProjectControl.isOffered,
            offersNewList: ListProjectControl.offersNewList(in: project.id,
                                                            moves: listService.projectMoves(listId: nil)))
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(sections, id: \.self) { section in
                    switch section {
                    case .defaultList: defaultListSection
                    case .lists: listsSection
                    case .details: detailsSection
                    case .delete: deleteSection
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(palette.bgPrimary)
            .navigationTitle(NSLocalizedString("project_mode.settings_title", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("actions.done", comment: "")) { dismiss() }
                        .accessibilityIdentifier("projectSettings.done")
                }
            }
            .task(id: project.id) { await boardRows.load(projectId: project.id) }
            .sheet(isPresented: $creatingList) {
                NewListInProjectSheet(project: current) { list in
                    dismiss()
                    onListCreated(list)
                }
            }
            .sheet(isPresented: $editing) { EditProjectSheet(project: current) }
            .confirmationDialog(
                String(format: NSLocalizedString("projects.delete_confirm", comment: ""), current.name),
                isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(NSLocalizedString("actions.delete", comment: ""), role: .destructive) {
                    ListProjectControl.deleteProject(id: project.id) { dismiss() }
                }
                .accessibilityIdentifier("projectSettings.deleteConfirm")
                Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
            } message: {
                Text(ProjectPeople.deletionDetail(NSLocalizedString("projects.delete_confirm_detail", comment: ""),
                                                  projectId: confirmingDelete ? project.id : nil))
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("projectSettings.\(project.id)")
    }

    // MARK: - Sections

    /// Where a task added in the project view goes: the core's choice, which follows the saved
    /// default while it is still one of the project's lists (ADEV-765).
    @ViewBuilder
    private var defaultListSection: some View {
        let choices = ProjectSettings.defaultListChoices(rowIds: boardRows.rowIds(projectId: project.id),
                                                         lists: listService.lists)
        if !choices.isEmpty {
            let currentId = try? ProjectViewRule.newTaskListId(
                projectId: project.id, savedListIds: boardRows.answers[project.id]?.savedListIds,
                lists: listService.lists, defaultListId: boardRows.defaultListId(projectId: project.id))
            Section {
                Picker(NSLocalizedString("project_mode.default_list", comment: ""), selection: Binding(
                    get: { currentId ?? choices[0].id },
                    set: { id in
                        guard id != currentId else { return }
                        _Concurrency.Task { await boardRows.saveDefaultList(id, projectId: project.id) }
                    })) {
                    ForEach(choices) { list in
                        Text(verbatim: list.name).tag(list.id)
                    }
                }
                .foregroundColor(palette.textPrimary)
                .accessibilityIdentifier("projectSettings.defaultList")
            } footer: {
                Text(NSLocalizedString("project_mode.default_list_footer", comment: ""))
            }
        }
    }

    /// The project's lists: which the board shows as rows, in what order, and a new one.
    private var listsSection: some View {
        let list = ProjectSettings.boardRowsList(for: current)
        let canEdit = ListProjectControl.offersEdit(of: current, userId: userId,
                                                    offered: ListProjectControl.isOffered)
        return Section(NSLocalizedString("project_mode.settings_section_lists", comment: "")) {
            BoardRowsEditor(list: list,
                            operations: ListSettingsLayout.operations(for: list, canEditSettings: canEdit,
                                                                      section: "boardRows")) { editor in
                editor
            }
            if ListProjectControl.offersNewList(in: project.id, moves: listService.projectMoves(listId: nil)) {
                Button {
                    creatingList = true
                } label: {
                    Label(NSLocalizedString("projects.new_list_in", comment: ""), systemImage: "plus")
                }
                .accessibilityIdentifier("projectSettings.newList")
            }
        }
    }

    private var detailsSection: some View {
        Section(NSLocalizedString("projects.details", comment: "")) {
            Button {
                editing = true
            } label: {
                Label(NSLocalizedString("projects.edit_project", comment: ""), systemImage: "slider.horizontal.3")
            }
            .accessibilityIdentifier("projectSettings.edit")
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                ProjectPeople.askToDelete(projectId: project.id) { confirmingDelete = true }
            } label: {
                Label(NSLocalizedString("projects.delete_project", comment: ""), systemImage: "trash")
            }
            .accessibilityIdentifier("projectSettings.delete")
        }
    }
}
#endif
