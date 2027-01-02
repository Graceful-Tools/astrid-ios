//  ProjectAdminTab.swift
//  Project settings ▸ Admin, on iPhone, iPad and Mac (ADEV-1679): the default list, the project's name
//  and colour, its lists and deleting it. Given core's tab it draws core's sections (ADEV-1685), and
//  the board rows and goals are on Project & Agents. Without one, while `project_members` is off, it is
//  the whole of Project settings on iPhone and iPad, as it was (ADEV-915).
//
//  What it shows is `ProjectSettings.sections`; each part reuses the editor that already does it
//  elsewhere: the board-rows editor from List Settings, New List in Project… from the sidebar, Edit
//  project… and Delete project… from Settings ▸ Projects.

import SwiftUI

struct ProjectAdminTab: View {
    let project: Project
    /// Core's Admin tab, or nil while `project_members` is off.
    var tab: ListSettingsLayout.Tab?
    /// Opens a list made here, as the sidebar's New List in Project… does.
    var onListCreated: (TaskList) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @StateObject private var boardRows = ProjectBoardRowsService.shared
    @StateObject private var listService = ListService.shared
    @StateObject private var movePrompt = ListMovePrompt()
    @ThemedPalette private var palette
    @State private var creatingList = false
    @State private var editing = false
    @State private var confirmingDelete = false

    private var userId: String? { AuthManager.shared.userId }

    private var offersNewList: Bool {
        ListProjectControl.offersNewList(in: project.id, moves: listService.projectMoves(listId: nil))
    }

    private var sections: [ProjectSettings.Section] {
        let offered = ListProjectControl.isOffered
        if let tab {
            return ProjectSettings.sections(
                tab: tab, offersDelete: ListProjectControl.offersDelete(of: project, userId: userId, offered: offered))
        }
        return ProjectSettings.sections(project: project, userId: userId, offered: offered, offersNewList: offersNewList)
    }

    var body: some View {
        page
            .task(id: project.id) { await boardRows.load(projectId: project.id) }
            .listMoveConfirmation(movePrompt)
            .sheet(isPresented: $creatingList) {
                #if os(macOS)
                MacNewListInProjectSheet(project: project, onCreated: onListCreated)
                #else
                NewListInProjectSheet(project: project, onCreated: onListCreated)
                #endif
            }
            .sheet(isPresented: $editing) { EditProjectSheet(project: project, showsGoals: tab == nil) }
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
            case .defaultList: ProjectDefaultListSection(project: project)
            case .lists: listsSection
            case .projectLists: projectListsSection
            case .details: detailsSection
            case .delete: deleteSection
            }
        }
    }

    // MARK: - Sections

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
            newListButton
        }
    }

    /// The lists in the project, each of which may be taken out where the core offers it, and a new
    /// one. Which of them the board shows is on Project & Agents.
    private var projectListsSection: some View {
        SettingsGroup(title: NSLocalizedString("list_settings.section.project_lists", comment: ""),
                      systemImage: "list.bullet") {
            ForEach(SettingsSubject.lists(of: project.id, in: listService.lists)) { list in
                HStack {
                    Text(verbatim: list.name).foregroundStyle(palette.textPrimary)
                    Spacer(minLength: 0)
                    if listService.projectMoves(listId: list.id).canLeave {
                        Button(NSLocalizedString("actions.remove", comment: ""), role: .destructive) {
                            _Concurrency.Task {
                                await movePrompt.request(listId: list.id, listName: list.name, to: nil,
                                                         projectName: project.name)
                            }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .accessibilityIdentifier("projectSettings.removeList.\(list.id)")
                    }
                }
            }
            newListButton
        }
    }

    @ViewBuilder private var newListButton: some View {
        if offersNewList {
            Button {
                creatingList = true
            } label: {
                Label(NSLocalizedString("projects.new_list_in", comment: ""), systemImage: "plus")
            }
            .accessibilityIdentifier("projectSettings.newList")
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

/// Where a task added in the project view goes: the core's choice, which follows the saved default
/// while it is still one of the project's lists (ADEV-765). The reader's own, so it is drawn on Admin,
/// and on Members for who has no Admin. The tab loads the board rows.
struct ProjectDefaultListSection: View {
    let project: Project
    @ObservedObject private var boardRows = ProjectBoardRowsService.shared
    @ObservedObject private var listService = ListService.shared
    @ThemedPalette private var palette

    var body: some View {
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
}
