//  ProjectSettings.swift
//  A project's own settings, opened from the gear in the project view's header (ADEV-915), the
//  way a list's gear opens List Settings. What the sheet shows is decided here; the view
//  (`ProjectSettingsSheet`) only draws it.
//
//  Jon, 2026-12-14: "Add project settings accessible through gear in header, just like list
//  settings. Default list, Add list, and rest of project settings from settings menu should be
//  here." Who may edit or delete is not decided here: it is `ListProjectControl.offersEdit` /
//  `offersDelete`, the server's bar, as in Settings ▸ Projects (`ProjectsSettings`).
//
//  Since ADEV-1685 the tabs and their sections are astrid-core's (`ListSettingsLayout.projectTabs`),
//  as List Settings' are. What stays here is for while `project_members` is off.

import Foundation

enum ProjectSettings {

    /// Core's tabs: Members, then Admin and Project & Agents for who may edit. While a project's
    /// people are not offered there is the Admin tab alone, drawn without a strip.
    static func tabs(showsPeople: Bool, canEdit: Bool) -> [ListSettingsLayout.Tab] {
        guard showsPeople else {
            return [.init(id: ListSettingsLayout.TabId.admin, titleKey: "list_settings.tab.admin", sections: [])]
        }
        return ListSettingsLayout.projectTabs(canEditSettings: canEdit)
    }

    /// The Mac has a gear for Project settings only while there are people to show in it: the rest is
    /// on the sidebar's right-click and the board, as it was.
    static func showsMacGear(project: Project?, offered: Bool, showsPeople: Bool) -> Bool {
        showsGear(project: project, offered: offered) && showsPeople
    }

    /// The Admin tab's sections, in order.
    enum Section: String, Equatable {
        /// Where a task added in the project view goes. The person's own choice, saved with their
        /// project view (ADEV-765/766), so anyone who sees the project picks theirs. Core's layout
        /// does not name it, because it is not the project's.
        case defaultList
        /// The board-rows editor for whoever may edit the project, and New List in Project… where
        /// the core offers it. While `project_members` is off.
        case lists
        /// Edit project… (name and colour), for the owner or a project admin.
        case details
        /// The project's lists: a new one, and taking one out.
        case projectLists
        /// Delete project…, for the owner.
        case delete
    }

    /// The gear shows on a project the person can see, only with Project Mode on.
    static func showsGear(project: Project?, offered: Bool) -> Bool {
        offered && project != nil
    }

    /// Core's Admin sections, as this build draws them. Colour is edited where the name is, so
    /// `appearance` has no row of its own.
    static func sections(tab: ListSettingsLayout.Tab, offersDelete: Bool) -> [Section] {
        [.defaultList] + tab.sectionIds.compactMap { id in
            switch id {
            case "nameAndDescription": return .details
            case "projectLists": return .projectLists
            case "dangerZone": return offersDelete ? .delete : nil
            default: return nil
            }
        }
    }

    /// While `project_members` is off.
    static func sections(project: Project, userId: String?, offered: Bool, offersNewList: Bool) -> [Section] {
        guard offered else { return [] }
        let canEdit = ListProjectControl.offersEdit(of: project, userId: userId, offered: offered)
        var sections: [Section] = [.defaultList]
        if canEdit || offersNewList { sections.append(.lists) }
        if canEdit { sections.append(.details) }
        if ListProjectControl.offersDelete(of: project, userId: userId, offered: offered) {
            sections.append(.delete)
        }
        return sections
    }

    /// The lists a default can be chosen from: the project's board rows, in their order, skipping
    /// a row whose list is no longer here.
    static func defaultListChoices(rowIds: [String], lists: [TaskList]) -> [TaskList] {
        let byId = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rowIds.compactMap { byId[$0] }
    }

    /// The stand-in list the board-rows editor is asked about: it reads only the project and
    /// whether this person may edit it, so a project needs no real list to show its rows.
    static func boardRowsList(for project: Project) -> TaskList {
        var list = TaskList(id: "project-settings-\(project.id)", name: project.name)
        list.projectId = project.id
        return list
    }
}
