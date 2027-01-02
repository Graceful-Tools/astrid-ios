//  ProjectPeople.swift
//  Who is on a list through its project, and what a change does to them (ADEV-1583; core ADEV-1579,
//  spec astrid-web `docs/specs/PROJECT_MEMBERSHIP.md`).
//
//  Every group, role and choice here is astrid-core's answer. This file reads it, names the commands
//  and puts the shared words together; it holds no rule about who may do what.

import AstridCore
import Foundation

enum ProjectPeople {

    /// Drawn only where projects are, and while the server has `project_members` on.
    @MainActor
    static var isOffered: Bool {
        #if DEBUG
        if UITestProjectPeople.isOn { return true }
        #endif
        return isOffered(projects: ListProjectControl.isOffered,
                         flagEnabled: FeatureFlagService.shared.isEnabled(.projectMembers))
    }

    static func isOffered(projects: Bool, flagEnabled: Bool) -> Bool { projects && flagEnabled }

    /// Is `list` in a project this person cannot see? They are a guest on the list, and who is in the
    /// project comes only from the list's own member read.
    static func isUnseen(_ list: TaskList, projects: [Project]) -> Bool {
        guard let projectId = list.projectId else { return false }
        return !projects.contains { $0.id == projectId && $0.members != nil }
    }

    // MARK: - What the core answers

    /// One person on a list, and what the reader may do to them.
    nonisolated struct Person: Decodable, Equatable, Identifiable {
        struct RoleChoice: Decodable, Equatable { let role: String }

        let userId: String
        let role: String?
        let projectRole: String?
        let adminOnList: Bool
        let listRoleChoices: [RoleChoice]
        let canRemove: Bool
        let projectRoleChoices: [String]
        let canRemoveFromProject: Bool
        let initials: String
        let user: User?

        var id: String { userId }
        var hasActions: Bool {
            !listRoleChoices.isEmpty || canRemove || !projectRoleChoices.isEmpty || canRemoveFromProject
        }
    }

    /// `listMembers`' `roster`: the Membership tab's two groups, each person once.
    nonisolated struct Roster: Decodable, Equatable {
        enum Leave: String, Decodable { case list, project }

        /// For somebody on this list only, the name the list's own member read gives (core ADEV-1637).
        /// Nil from an older server.
        let projectName: String?
        let fromProject: [Person]
        let onlyOnList: [Person]
        let canAddToList: Bool
        let canAddToProject: Bool
        let leave: Leave?
        /// Why somebody who manages the project still cannot add to it. Project settings only.
        var cannotAddKey: String?
    }

    /// `projectMembers`: everybody in a project, and what the reader may do to each (ADEV-1679).
    nonisolated struct Members: Decodable, Equatable {
        struct Row: Decodable, Equatable {
            let userId: String
            let role: String?
            let roleChoices: [String]
            let canRemove: Bool
            let initials: String
            let user: User?
        }

        let members: [Row]
        /// Nobody has accepted these. The core answers them to managers only.
        let invitations: [Invitation]
        let canAdd: Bool
        /// May the reader put an agent of their own in it (ADEV-1682)? Nil from an older core.
        let canAddOwnAgent: Bool?
        let canLeave: Bool
        let cannotAddKey: String?

        /// Somebody in the project, by address: what an agent is added by.
        func userId(email: String?) -> String? {
            guard let email, !email.isEmpty else { return nil }
            return members.first { $0.user?.email == email }?.userId
        }

        /// Project settings' people, as the roster a list's Membership tab draws: one group, with
        /// nothing about a list in it.
        func roster(projectName: String?) -> Roster {
            Roster(projectName: projectName,
                   fromProject: members.map {
                       Person(userId: $0.userId, role: $0.role, projectRole: $0.role, adminOnList: false,
                              listRoleChoices: [], canRemove: false, projectRoleChoices: $0.roleChoices,
                              canRemoveFromProject: $0.canRemove, initials: $0.initials, user: $0.user)
                   },
                   onlyOnList: [], canAddToList: false, canAddToProject: canAdd,
                   leave: canLeave ? .project : nil, cannotAddKey: cannotAddKey)
        }
    }

    /// Somebody a change concerns, by name.
    nonisolated struct Affected: Decodable, Equatable {
        let userId: String
        let initials: String
        let user: User?
    }

    /// Who gains and loses access when a list moves or a project goes.
    nonisolated struct AccessChange: Decodable, Equatable {
        let gains: [Affected]
        let loses: [Affected]
        let namesShown: Int

        var isEmpty: Bool { gains.isEmpty && loses.isEmpty }
    }

    nonisolated struct ListName: Decodable, Equatable {
        let id: String
        let name: String
    }

    /// What somebody taken out of the project loses and keeps.
    nonisolated struct Departure: Decodable, Equatable {
        let loses: [ListName]
        let stillOnLists: [ListName]
        let alsoRemovable: [ListName]
        let notRemovable: [ListName]
        /// Their own agents, which leave the project with them (ADEV-1682).
        var agents: [Affected]?
    }

    nonisolated struct Invitation: Decodable, Equatable, Identifiable {
        let id: String
        let email: String
        let role: String
    }

    // MARK: - Commands

    nonisolated static func rosterCommand(listId: String, refresh: Bool) -> CoreCommand {
        CoreCommand(kind: refresh ? "refreshListMembers" : "listMembers", ["listId": .value(listId)])
    }

    nonisolated static func membersCommand(projectId: String, refresh: Bool) -> CoreCommand {
        CoreCommand(kind: refresh ? "refreshProjectMembers" : "projectMembers", ["projectId": .value(projectId)])
    }

    nonisolated static func inviteCommand(projectId: String, email: String, role: String) -> CoreCommand {
        CoreCommand(kind: "inviteToProject",
                    ["projectId": .value(projectId), "email": .value(email), "role": .value(role)])
    }

    nonisolated static func setRoleCommand(projectId: String, userId: String, role: String) -> CoreCommand {
        CoreCommand(kind: "setProjectMemberRole",
                    ["projectId": .value(projectId), "userId": .value(userId), "role": .value(role)])
    }

    nonisolated static func removeCommand(projectId: String, userId: String, alsoFromLists: Bool) -> CoreCommand {
        CoreCommand(kind: "removeProjectMember",
                    ["projectId": .value(projectId), "userId": .value(userId), "alsoFromLists": .value(alsoFromLists)])
    }

    nonisolated static func leaveCommand(projectId: String) -> CoreCommand {
        CoreCommand(kind: "leaveProject", ["projectId": .value(projectId)])
    }

    nonisolated static func cancelInvitationCommand(projectId: String, invitationId: String) -> CoreCommand {
        CoreCommand(kind: "cancelProjectInvitation",
                    ["projectId": .value(projectId), "invitationId": .value(invitationId)])
    }

    nonisolated static func previewMoveCommand(listId: String, projectId: String?) -> CoreCommand {
        var command = CoreCommand(kind: "previewListMove", ["listId": .value(listId)])
        command.set("projectId", projectId)
        return command
    }

    nonisolated static func previewDeletionCommand(projectId: String) -> CoreCommand {
        CoreCommand(kind: "previewProjectDeletion", ["projectId": .value(projectId)])
    }

    /// Without `userId`, what leaving means for the reader.
    nonisolated static func previewDepartureCommand(projectId: String, userId: String?) -> CoreCommand {
        var command = CoreCommand(kind: "previewProjectDeparture", ["projectId": .value(projectId)])
        command.set("userId", userId)
        return command
    }

    // MARK: - Words

    private static func text(_ key: String) -> String { NSLocalizedString(key, comment: "") }
    private static func text(_ key: String, _ value: String) -> String { String(format: text(key), value) }

    /// "From Launch", or "From Project" while its name is not known.
    static func groupTitle(projectName: String?) -> String {
        text("project_people.group.from_project", projectName ?? text("projects.project"))
    }

    static func removeTitle(projectName: String?) -> String {
        text("project_people.remove.action", projectName ?? text("projects.project"))
    }

    static func roleLabel(_ role: String?) -> String {
        switch role {
        case "owner": return text("lists.owner")
        case "admin": return text("lists.admin_role")
        default: return text("lists.member_role")
        }
    }

    /// The person's name, or what stands in for one: their address when the core shows it, else the
    /// initials it made.
    static func name(of user: User?, initials: String) -> String {
        for name in [user?.name, user?.email] {
            if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        }
        return initials
    }

    /// "Ann, Bob, Cy and 4 more": as many names as the core says to show, then a count.
    static func names(_ people: [Affected], shown: Int) -> String {
        let named = people.prefix(shown).map { name(of: $0.user, initials: $0.initials) }.joined(separator: ", ")
        let rest = people.count - min(shown, people.count)
        return rest == 0 ? named : String(format: text("project_people.names_and_more"), named, String(rest))
    }

    /// Who will get access and who will lose it, a line each; empty when nobody does.
    static func moveDetail(_ change: AccessChange) -> String {
        [("project_people.move.gain_access", change.gains), ("project_people.move.lose_access", change.loses)]
            .filter { !$0.1.isEmpty }
            .map { text($0.0, names($0.1, shown: change.namesShown)) }
            .joined(separator: "\n")
    }

    /// What removing somebody from the project does: the lists they lose, the ones they stay on, and
    /// of those the ones the reader cannot take them off.
    static func removalDetail(_ departure: Departure) -> String {
        var lines: [(String, [ListName])] = [
            ("project_people.remove.loses_lists", departure.loses),
            ("project_people.remove.still_on", departure.stillOnLists),
        ]
        if !departure.alsoRemovable.isEmpty {
            lines.append(("project_people.remove.not_removed", departure.notRemovable))
        }
        return (lines.filter { !$0.1.isEmpty }.map { text($0.0, listNames($0.1)) } + agentsLeaving(departure))
            .joined(separator: "\n")
    }

    static func leaveDetail(_ departure: Departure) -> String {
        let stays = departure.stillOnLists
        return ((stays.isEmpty ? [] : [text("project_people.leave.still_on", listNames(stays))]) + agentsLeaving(departure))
            .joined(separator: "\n")
    }

    /// The agents that go with their owner, as a line, or nothing.
    private static func agentsLeaving(_ departure: Departure) -> [String] {
        guard let agents = departure.agents, !agents.isEmpty else { return [] }
        return [text("project_people.remove.agents_leave", names(agents, shown: agents.count))]
    }

    private static func listNames(_ lists: [ListName]) -> String { lists.map(\.name).joined(separator: ", ") }

    /// What List Settings says before a list leaves its project: what happens to its tasks, and who
    /// loses access.
    @MainActor
    static func leaveProjectDetail(listId: String) async -> String {
        let base = text("projects.leave_confirm_detail")
        guard isOffered, let change = await ProjectPeopleService.shared.previewMove(listId: listId, to: nil),
              !change.isEmpty else { return base }
        return base + "\n\n" + moveDetail(change)
    }

    /// Open a project's delete dialog once who loses its lists is known, which the core answers off
    /// the main thread only. While the feature is off it opens at once.
    @MainActor
    static func askToDelete(projectId: String?, open: @escaping @MainActor () -> Void) {
        guard isOffered, let projectId else { return open() }
        _Concurrency.Task {
            await ProjectPeopleService.shared.readDeletion(of: projectId)
            open()
        }
    }

    /// A delete dialog's message, with how many people lose the project's lists.
    @MainActor
    static func deletionDetail(_ base: String, projectId: String?) -> String {
        guard isOffered, let projectId else { return base }
        return deletionDetail(base, change: ProjectPeopleService.shared.deletions[projectId])
    }

    static func deletionDetail(_ base: String, change: AccessChange?) -> String {
        guard let change, !change.loses.isEmpty else { return base }
        return base + "\n\n" + text("project_people.delete.lose_access", String(change.loses.count))
    }

    /// The shared words for a refusal, or nil where there are none.
    static func refusalKey(for code: String?) -> String? {
        switch code {
        case "PROJECT_MEMBERS_FORBIDDEN": return "project_people.refused.forbidden"
        case "PROJECT_OWNER_FIXED": return "project_people.refused.owner_fixed"
        case "AGENT_NOT_YOURS": return "agents.personal.not_your_agent"
        case "AGENTS_ARE_MEMBERS": return "project_people.refused.agent_role"
        case "PROJECT_MEMBERS_ON_GITHUB": return "project_people.refused.on_github"
        case "PROJECT_IS_GOALS_ONLY": return "project_people.refused.goals_only"
        case "MEMBER_VIA_PROJECT": return "project_people.here_through_project"
        default: return nil
        }
    }

    static func message(for error: Error) -> String {
        guard let failure = error as? CoreFailure else { return error.localizedDescription }
        return refusalKey(for: failure.code).map(text) ?? failure.message
    }
}
