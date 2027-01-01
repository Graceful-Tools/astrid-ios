//  ProjectPeopleViews.swift
//  A list's people when the list is in a project (ADEV-1583): the two groups of the Membership tab,
//  where a new person goes, leaving the project, and asking before a list moves.
//
//  Written once for iPhone, iPad and Mac. What each person may be offered is the core's answer
//  (`ProjectPeople.Person`); these views draw it.

import SwiftUI

// MARK: - The two groups

/// "From Launch" and "Only on this list". Each person is in one of them. In project settings there is
/// no list, and the project's people are one group with no heading (ADEV-1679).
struct ProjectPeopleGroups: View {
    let list: TaskList?
    let projectId: String
    let roster: ProjectPeople.Roster
    /// The list's people changed, so the copy of the list the screen holds is behind.
    var onChange: () -> Void = {}
    @ObservedObject private var service = ProjectPeopleService.shared
    @ThemedPalette private var palette
    #if os(macOS)
    @State private var profileTarget: MacProfileTarget?
    #endif

    /// What the service knows this tab by.
    private var tab: String { list?.id ?? projectId }

    var body: some View {
        let fromTitle = list == nil ? nil : ProjectPeople.groupTitle(projectName: roster.projectName)
        SettingsGroup(title: fromTitle, systemImage: "person.3") { projectRows }
            #if os(macOS)
            .sheet(item: $profileTarget) { MacUserProfileView(userId: $0.id) }
            #endif
        if !roster.onlyOnList.isEmpty {
            SettingsGroup(title: NSLocalizedString("project_people.group.only_on_list", comment: ""),
                          systemImage: "person.2") { rows(roster.onlyOnList) }
        }
    }

    @ViewBuilder private var projectRows: some View {
        if let message = service.errors[tab] {
            Text(message).font(Theme.Typography.caption1()).foregroundStyle(palette.errorInk)
                .accessibilityIdentifier("projectPeople.error")
        }
        rows(roster.fromProject)
        ForEach(service.invitations(in: projectId)) { invitationRow($0) }
    }

    private func rows(_ people: [ProjectPeople.Person]) -> some View {
        ForEach(people) { person in
            ProjectPersonRow(person: person, projectName: roster.projectName,
                             isBusy: service.changing == tab, face: { face(person) },
                             act: { act($0, on: person) },
                             preview: { await service.previewDeparture(projectId: projectId, userId: person.userId) })
        }
    }

    /// Who it is. Opens their profile, except an agent's, which has none.
    @ViewBuilder private func face(_ person: ProjectPeople.Person) -> some View {
        let face = ProjectPersonFace(person: person)
        #if os(macOS)
        face.macOpensProfile(MacProfileLink.userId(authorId: person.userId, isAgent: person.user?.isAIAgent == true),
                             target: $profileTarget)
        #else
        face.background {
            NavigationLink(destination: UserProfileView(userId: person.userId)) { EmptyView() }.opacity(0)
        }
        #endif
    }

    /// Somebody invited to the whole project who has not joined yet. Managers only, as the core says.
    private func invitationRow(_ invitation: ProjectPeople.Invitation) -> some View {
        HStack(spacing: Theme.spacing12) {
            Image(systemName: "envelope").foregroundStyle(palette.textMuted)
            VStack(alignment: .leading, spacing: .zero) {
                Text(verbatim: invitation.email).foregroundStyle(palette.textPrimary)
                Text(NSLocalizedString("lists.pending", comment: ""))
                    .font(Theme.Typography.caption2()).foregroundStyle(palette.textSecondary)
            }
            Spacer(minLength: 0)
            Text(ProjectPeople.roleLabel(invitation.role))
                .font(Theme.Typography.caption1()).foregroundStyle(palette.textMuted)
            Button(role: .destructive) {
                _Concurrency.Task { await service.cancelInvitation(invitation.id, in: projectId, from: list?.id) }
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(palette.textMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("lists.cancel_invite", comment: ""))
        }
    }

    private func act(_ action: ProjectPersonAction, on person: ProjectPeople.Person) {
        let userId = person.userId
        _Concurrency.Task {
            let done: Bool
            switch action {
            // The two about a list are offered only on one (`ProjectPeople.Members.roster`).
            case .listRole(let role):
                guard let list else { return }
                done = await service.setListRole(role, userId: userId, on: list.id, projectId: projectId)
            case .projectRole(let role):
                done = await service.setProjectRole(role, userId: userId, in: projectId, from: list?.id)
            case .removeFromList:
                guard let list else { return }
                done = await service.removeFromList(userId: userId, on: list.id, projectId: projectId)
            case .removeFromProject(let alsoFromLists):
                done = await service.removeFromProject(userId: userId, alsoFromLists: alsoFromLists,
                                                       in: projectId, from: list?.id)
            }
            if done { onChange() }
        }
    }
}

private enum ProjectPersonAction {
    case listRole(String)
    case projectRole(String)
    case removeFromList
    case removeFromProject(alsoFromLists: Bool)
}

private struct ProjectPersonFace: View {
    let person: ProjectPeople.Person
    @ThemedPalette private var palette

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            CachedAsyncImage(url: person.user?.cachedImageURL.flatMap { URL(string: $0) }) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                InitialsAvatar(initials: person.initials, shape: Circle(), font: Theme.Typography.caption1())
            }
            .frame(width: Theme.spacing32, height: Theme.spacing32)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: .zero) {
                Text(verbatim: ProjectPeople.name(of: person.user, initials: person.initials))
                    .foregroundStyle(palette.textPrimary)
                // The core leaves an address out where the reader may not see it.
                if let email = person.user?.email, person.user?.name?.isEmpty == false {
                    Text(verbatim: email).font(Theme.Typography.caption2()).foregroundStyle(palette.textSecondary)
                }
                if person.adminOnList {
                    Text(NSLocalizedString("project_people.admin_on_list", comment: ""))
                        .font(Theme.Typography.caption2()).foregroundStyle(palette.textSecondary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

private struct ProjectPersonRow<Face: View>: View {
    let person: ProjectPeople.Person
    let projectName: String?
    let isBusy: Bool
    @ViewBuilder let face: () -> Face
    let act: (ProjectPersonAction) -> Void
    /// What taking them out of the project comes to, read before it is asked.
    let preview: () async -> ProjectPeople.Departure?
    @State private var departure: ProjectPeople.Departure?
    @State private var confirming = false
    @ThemedPalette private var palette

    private var removeTitle: String { ProjectPeople.removeTitle(projectName: projectName) }

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            face()
            Spacer(minLength: 0)
            // The project role for somebody from the project: what they are on this list beside it is
            // said under their name.
            Text(ProjectPeople.roleLabel(person.projectRole ?? person.role))
                .font(Theme.Typography.caption1()).foregroundStyle(palette.textMuted)
            if person.hasActions {
                Menu { choices } label: {
                    Image(systemName: "ellipsis").foregroundStyle(palette.textSecondary)
                        .frame(minWidth: Theme.spacing32, minHeight: Theme.spacing32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .disabled(isBusy)
                .accessibilityLabel(ProjectPeople.name(of: person.user, initials: person.initials))
                .accessibilityIdentifier("projectPeople.actions.\(person.userId)")
            }
        }
        .confirmationDialog(removeTitle, isPresented: $confirming, titleVisibility: .visible,
                            presenting: departure) { departure in
            Button(removeTitle, role: .destructive) { act(.removeFromProject(alsoFromLists: false)) }
            if !departure.alsoRemovable.isEmpty {
                Button(NSLocalizedString("project_people.remove.also_from_lists", comment: ""), role: .destructive) {
                    act(.removeFromProject(alsoFromLists: true))
                }
            }
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
        } message: { Text(ProjectPeople.removalDetail($0)) }
    }

    @ViewBuilder private var choices: some View {
        if person.projectRole != nil {
            if !person.listRoleChoices.isEmpty {
                Toggle(NSLocalizedString("project_people.admin_on_list", comment: ""), isOn: Binding(
                    get: { person.adminOnList }, set: { act(.listRole($0 ? "admin" : "member")) }))
            }
            if !person.projectRoleChoices.isEmpty {
                Picker(projectName ?? NSLocalizedString("projects.project", comment: ""), selection: Binding(
                    get: { person.projectRole ?? "" }, set: { act(.projectRole($0)) })) {
                    ForEach(person.projectRoleChoices, id: \.self) { Text(ProjectPeople.roleLabel($0)).tag($0) }
                }
                .pickerStyle(.menu)
            }
            if person.canRemoveFromProject {
                Button(removeTitle, systemImage: "trash", role: .destructive) {
                    _Concurrency.Task {
                        departure = await preview()
                        confirming = departure != nil
                    }
                }
            }
        } else {
            ForEach(person.listRoleChoices.map(\.role).filter { $0 != person.role }, id: \.self) { role in
                Button(NSLocalizedString(role == "admin" ? "lists.make_admin" : "lists.make_member", comment: ""),
                       systemImage: role == "admin" ? "star" : "person") { act(.listRole(role)) }
            }
            if person.canRemove {
                Button(NSLocalizedString("lists.remove", comment: ""), systemImage: "trash", role: .destructive) {
                    act(.removeFromList)
                }
            }
        }
    }
}

// MARK: - Where a new person goes

/// "Only this list" or "The whole project", which says what that includes.
struct ProjectAddScopePicker: View {
    let projectName: String
    @Binding var wholeProject: Bool

    var body: some View {
        Picker("", selection: $wholeProject) {
            Text(NSLocalizedString("project_people.add.only_this_list", comment: "")).tag(false)
            Text(NSLocalizedString("project_people.add.whole_project", comment: "")).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("projectPeople.addScope")
        if wholeProject { WholeProjectNote(projectName: projectName) }
    }
}

/// "They'll see every list in Launch, including lists added later." Project settings, where adding is
/// always to the whole project, shows it alone.
struct WholeProjectNote: View {
    let projectName: String
    @ThemedPalette private var palette

    var body: some View {
        Text(String(format: NSLocalizedString("project_people.add.whole_project_note", comment: ""), projectName))
            .font(Theme.Typography.caption1())
            .foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("projectPeople.wholeProjectNote")
    }
}

// MARK: - Leaving

/// "Leave project", for somebody who is on the list through it, or from the project's own settings.
struct LeaveProjectButton: View {
    let list: TaskList?
    let projectId: String
    let projectName: String?
    /// They left, and what this was drawn on went too: the list, or the project.
    var onGone: () -> Void = {}
    @State private var departure: ProjectPeople.Departure?
    @State private var confirming = false

    private var title: String { NSLocalizedString("project_people.leave.action", comment: "") }

    var body: some View {
        Button(title, systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            _Concurrency.Task {
                departure = await ProjectPeopleService.shared.previewDeparture(projectId: projectId, userId: nil)
                confirming = departure != nil
            }
        }
        .accessibilityIdentifier("projectPeople.leave")
        .confirmationDialog(projectName ?? title, isPresented: $confirming, titleVisibility: .visible,
                            presenting: departure) { _ in
            Button(title, role: .destructive, action: leave)
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
        } message: { Text(ProjectPeople.leaveDetail($0)) }
    }

    private func leave() {
        _Concurrency.Task {
            guard await ProjectPeopleService.shared.leaveProject(projectId, from: list?.id) else { return }
            if list.flatMap({ ListService.shared.getList(id: $0.id) }) == nil { onGone() }
        }
    }
}

// MARK: - Moving a list

extension View {
    /// Shows `prompt`'s question, who gains and who loses access, before the list moves.
    func listMoveConfirmation(_ prompt: ListMovePrompt) -> some View {
        modifier(ListMoveConfirmation(prompt: prompt))
    }
}

private struct ListMoveConfirmation: ViewModifier {
    @ObservedObject var prompt: ListMovePrompt

    func body(content: Content) -> some View {
        // Shown again for the next one when a drop carried several lists.
        let ask = prompt.asks.first
        content.alert(ask?.title ?? "", isPresented: Binding(get: { ask != nil }, set: { _ in }), presenting: ask) { ask in
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { prompt.answer(ask, moves: false) }
            Button(NSLocalizedString(ask.projectId == nil ? "projects.remove_from" : "projects.move_to", comment: ""),
                   role: ask.projectId == nil ? .destructive : nil) { prompt.answer(ask, moves: true) }
        } message: { Text($0.detail) }
    }
}
