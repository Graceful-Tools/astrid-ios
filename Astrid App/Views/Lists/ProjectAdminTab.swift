//  ProjectAdminTab.swift
//  Project settings ▸ Admin, on iPhone, iPad and Mac (ADEV-1679): the default list, the project's
//  lists, its details and deleting it. It was the whole of Project settings on iPhone and iPad
//  (ADEV-915), and still is while `project_members` is off. What it shows is
//  `ProjectSettings.sections`; each part reuses the editor that already does it elsewhere: the
//  board-rows editor from List Settings, New List in Project… from the sidebar, Edit project… and
//  Delete project… from Settings ▸ Projects.

import SwiftUI

struct ProjectAdminTab: View {
    let project: Project
    /// Opens a list made here, as the sidebar's New List in Project… does.
    var onListCreated: (TaskList) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @StateObject private var boardRows = ProjectBoardRowsService.shared
    @StateObject private var listService = ListService.shared
    @ThemedPalette private var palette
    @State private var creatingList = false
    @State private var editing = false
    @State private var confirmingDelete = false

    private var userId: String? { AuthManager.shared.userId }

    private var sections: [ProjectSettings.Section] {
        ProjectSettings.sections(
            project: project, userId: userId, offered: ListProjectControl.isOffered,
            offersNewList: ListProjectControl.offersNewList(in: project.id,
                                                            moves: listService.projectMoves(listId: nil)))
    }

    var body: some View {
        page
            .task(id: project.id) { await boardRows.load(projectId: project.id) }
            .sheet(isPresented: $creatingList) {
                #if os(macOS)
                MacNewListInProjectSheet(project: project, onCreated: onListCreated)
                #else
                NewListInProjectSheet(project: project, onCreated: onListCreated)
                #endif
            }
            .sheet(isPresented: $editing) { EditProjectSheet(project: project) }
            .confirmationDialog(
                String(format: NSLocalizedString("projects.delete_confirm", comment: ""), project.name),
                isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(NSLocalizedString("actions.delete", comment: ""), role: .destructive) {
                    ListProjectControl.deleteProject(id: project.id, then: onDeleted)
                }
                .accessibilityIdentifier("projectSettings.deleteConfirm")
                Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
            } message: {
                Text(ProjectPeople.deletionDetail(NSLocalizedString("projects.delete_confirm_detail", comment: ""),
                                                  projectId: confirmingDelete ? project.id : nil))
            }
    }

    private var page: some View {
        #if os(macOS)
        MacSettingsColumn(padding: 0) { groups }
        #else
        Form { groups }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(palette.bgPrimary)
        #endif
    }

    private var groups: some View {
        ForEach(sections, id: \.self) { section in
            switch section {
            case .defaultList: defaultListSection
            case .lists: listsSection
            case .details: detailsSection
            case .delete: deleteSection
            }
        }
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
            SettingsGroup(systemImage: "tray.and.arrow.down",
                          note: NSLocalizedString("project_mode.default_list_footer", comment: "")) {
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
            }
        }
    }

    /// The project's lists: which the board shows as rows, in what order, and a new one.
    private var listsSection: some View {
        let list = ProjectSettings.boardRowsList(for: project)
        let canEdit = ListProjectControl.offersEdit(of: project, userId: userId,
                                                    offered: ListProjectControl.isOffered)
        return SettingsGroup(title: NSLocalizedString("project_mode.settings_section_lists", comment: ""),
                             systemImage: "rectangle.split.1x2") {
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
        SettingsGroup(title: NSLocalizedString("projects.details", comment: ""), systemImage: "pencil") {
            Button {
                editing = true
            } label: {
                Label(NSLocalizedString("projects.edit_project", comment: ""), systemImage: "slider.horizontal.3")
            }
            .accessibilityIdentifier("projectSettings.edit")
        }
    }

    private var deleteSection: some View {
        SettingsGroup(systemImage: "exclamationmark.triangle", destructive: true) {
            Button(role: .destructive) {
                ProjectPeople.askToDelete(projectId: project.id) { confirmingDelete = true }
            } label: {
                Label(NSLocalizedString("projects.delete_project", comment: ""), systemImage: "trash")
            }
            .accessibilityIdentifier("projectSettings.delete")
        }
    }
}
