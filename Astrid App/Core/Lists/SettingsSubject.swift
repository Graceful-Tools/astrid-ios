//  SettingsSubject.swift
//  What a settings view is for: a list or a project (ADEV-1685). They are two sources for one pattern
//  (Jon, 2027-01-01), so a section is written once and given one of these. Who may do what is still
//  `ListPermissions`' and `ListProjectControl`'s answer, and what is shown is astrid-core's.

import Foundation

@MainActor
enum SettingsSubject {
    case list(TaskList)
    case project(Project)

    var id: String {
        switch self {
        case .list(let list): return list.id
        case .project(let project): return project.id
        }
    }

    var projectId: String? {
        switch self {
        case .list(let list): return list.projectId
        case .project(let project): return project.id
        }
    }

    var settingsFor: ListSettingsLayout.SettingsFor {
        switch self {
        case .list: return .list
        case .project: return .project
        }
    }

    var canEditSettings: Bool {
        let userId = AuthManager.shared.userId
        switch self {
        case .list(let list): return ListPermissions.canEditSettings(list, userId: userId)
        case .project(let project):
            return ListProjectControl.offersEdit(of: project, userId: userId, offered: ListProjectControl.isOffered)
        }
    }

    /// May the reader bring an agent of their own? A project's answer is in its people (`canAddOwnAgent`).
    var canAddOwnAgent: Bool {
        switch self {
        case .list(let list): return ListPermissions.canAddOwnAgent(to: list, userId: AuthManager.shared.userId)
        case .project(let project): return ProjectPeopleService.shared.members[project.id]?.canAddOwnAgent ?? false
        }
    }

    /// The lists a setting stored on a list is read from and written to: the list, or every list in the
    /// project. A project has no agent settings of its own.
    var lists: [TaskList] {
        switch self {
        case .list(let list): return [ListService.shared.getList(id: list.id) ?? list]
        case .project(let project): return Self.lists(of: project.id, in: ListService.shared.lists)
        }
    }

    nonisolated static func lists(of projectId: String, in lists: [TaskList]) -> [TaskList] {
        lists.filter { $0.projectId == projectId && $0.listType != "status" && $0.isVirtual != true }
    }

    /// Core's title for a part of the Members tab, or nil where core does not offer it here.
    func titleKey(ofPart id: String) -> String? {
        ListSettingsLayout.parts(settingsFor: settingsFor, canEditSettings: canEditSettings,
                                 canEditTasks: canAddOwnAgent)
            .first { $0.id == id }?.titleKey
    }
}
