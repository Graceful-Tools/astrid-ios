//  ProjectMembersTab.swift
//  Project settings ▸ Members (ADEV-1679): everybody in the project, adding somebody, and leaving.
//  iPhone, iPad and Mac.
//
//  The people are the roster a list's Members tab draws (`ProjectPeopleGroups`), given no list. Adding
//  is always to the whole project, so it says what that includes and never asks where.

import SwiftUI

struct ProjectMembersTab: View {
    let project: Project
    /// They left, so there is no project here to show.
    var onLeft: () -> Void = {}
    @ObservedObject private var service = ProjectPeopleService.shared
    @ThemedPalette private var palette
    #if os(iOS)
    @State private var addingMember = false
    #endif

    var body: some View {
        page
            .task(id: project.id) { await service.load(project) }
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
            if roster.leave == .project {
                SettingsGroup(systemImage: "exclamationmark.triangle", destructive: true) {
                    LeaveProjectButton(list: nil, projectId: project.id, projectName: project.name, onGone: onLeft)
                }
            }
        }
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
