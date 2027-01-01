//  ProjectMembersTab.swift
//  Project settings ▸ Members (ADEV-1679): everybody in the project, adding somebody, its agents
//  (ADEV-1685), and leaving. iPhone, iPad and Mac.
//
//  The people are the roster a list's Members tab draws (`ProjectPeopleGroups`), given no list, and the
//  agents are its two agent sections. Adding is always to the whole project, so it says what that
//  includes and never asks where.

import SwiftUI

struct ProjectMembersTab: View {
    let project: Project
    /// For who has no Admin tab: where their own new tasks go, which is theirs to choose.
    var showsDefaultList = false
    /// They left, so there is no project here to show.
    var onLeft: () -> Void = {}
    @ObservedObject private var service = ProjectPeopleService.shared
    @StateObject private var ownAgents = CustomAgentsModel()
    @StateObject private var sharedAgents = SharedAgentsModel()
    @ThemedPalette private var palette
    #if os(iOS)
    @State private var addingMember = false
    #endif

    private var subject: SettingsSubject { .project(project) }

    var body: some View {
        page
            .task(id: project.id) { await service.load(project) }
            .task(id: project.id) { await sharedAgents.load() }
            .task(id: project.id) { await ProjectBoardRowsService.shared.load(projectId: project.id) }
            .loadsOwnAgents(ownAgents, for: subject)
    }

    @ViewBuilder private var groups: some View {
        if let roster = service.roster(for: project) {
            ProjectPeopleGroups(list: nil, projectId: project.id, roster: roster)
            if roster.canAddToProject {
                addGroup
            } else if let key = roster.cannotAddKey {
                SettingsGroup(systemImage: "info.circle") {
                    Text(NSLocalizedString(key, comment: "")).foregroundStyle(palette.textSecondary)
                }
            }
            YourAgentsSection(subject: subject, model: ownAgents) { _ in }
            if roster.canAddToProject { agents }
            if showsDefaultList { ProjectDefaultListSection(project: project) }
            if roster.leave == .project {
                SettingsGroup(systemImage: "exclamationmark.triangle", destructive: true) {
                    LeaveProjectButton(list: nil, projectId: project.id, projectName: project.name, onGone: onLeft)
                }
            }
        }
    }

    /// An agent joins as a member, and is then on every list in the project (ADEV-1682).
    private var agents: some View {
        let members = service.members[project.id]
        return SharedAgentsSection(
            subject: subject, model: sharedAgents,
            seat: { members?.userId(email: $0.email) == nil ? .absent : .here },
            isBusy: { _ in service.changing == project.id },
            add: { agent in
                guard let email = agent.email else { return }
                _Concurrency.Task { await service.add(email: email, role: "member", to: project.id, from: nil) }
            },
            remove: { agent in
                guard let userId = members?.userId(email: agent.email) else { return }
                _Concurrency.Task {
                    await service.removeFromProject(userId: userId, alsoFromLists: false, in: project.id, from: nil)
                }
            })
    }

    #if os(macOS)
    private var page: some View { MacSettingsColumn(padding: 0) { groups } }

    private var addGroup: some View {
        MacInviteCard(excludeListId: nil) { email, role, clear in
            _Concurrency.Task {
                if await service.add(email: email, role: role, to: project.id, from: nil) { clear() }
            }
        } scope: {
            WholeProjectNote(projectName: project.name)
        }
    }
    #else
    private var page: some View {
        Form { groups }
            .scrollContentBackground(.hidden)
            .background(palette.bgPrimary)
            .sheet(isPresented: $addingMember) {
                AddMemberSheet(onAdd: { email, role in
                    _Concurrency.Task { await service.add(email: email, role: role, to: project.id, from: nil) }
                }, projectName: project.name)
                .keyboardAwareModal()
            }
    }

    private var addGroup: some View {
        SettingsGroup(systemImage: "person.badge.plus") {
            Button { addingMember = true } label: {
                Label(NSLocalizedString("lists.add_member", comment: ""), systemImage: "person.badge.plus")
                    .foregroundStyle(palette.accent)
            }
            .accessibilityIdentifier("membership.addMember")
        }
    }
    #endif
}
