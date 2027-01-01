//  ProjectPeopleService.swift
//  The people a list's Membership tab draws when the list is in a project, and every way to change
//  who is in the project (ADEV-1583) — through astrid-core. Project settings' Members tab draws the
//  same people with no list (ADEV-1679): `listId` is then nil, and the project's id stands for the tab.
//
//  A change to a project's people goes to the server at once and is never queued: a removal that only
//  looked done would leave somebody reading every list (core ADEV-1579). So nothing is drawn before
//  the server agrees, and a refusal is said on the tab.

import AstridCore
import Combine
import Foundation

@MainActor
final class ProjectPeopleService: ObservableObject {
    static let shared = ProjectPeopleService()

    /// listId → its two groups, for the lists a screen has asked about.
    @Published private(set) var rosters: [String: ProjectPeople.Roster] = [:]
    /// projectId → its people and the invitations nobody has accepted, for the same screens.
    @Published private(set) var members: [String: ProjectPeople.Members] = [:]
    /// listId, or projectId for project settings → why the last change made from its tab failed.
    @Published private(set) var errors: [String: String] = [:]
    /// The list, or the project, whose tab is waiting for the server.
    @Published private(set) var changing: String?

    private let core: @MainActor () -> CoreSession
    private let reloadLists: @MainActor () async -> Void
    private var memberChanges: AnyCancellable?

    init(core: (@MainActor () -> CoreSession)? = nil, reloadLists: (@MainActor () async -> Void)? = nil) {
        self.core = core ?? { AppCore.shared.session }
        self.reloadLists = reloadLists ?? {
            await ProjectService.shared.reload()
            await ListService.shared.reload()
        }
        if core == nil {
            // Every seat added, changed or removed on a list goes through `ListMemberService`.
            memberChanges = ListMemberService.shared.$membersByList.dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.rereadAll() }
        }
    }

    // MARK: - Reading

    /// The groups to draw for `list`, or nil where the tab stays as it is without projects.
    func roster(for list: TaskList) -> ProjectPeople.Roster? {
        guard ProjectPeople.isOffered, list.projectId != nil else { return nil }
        return rosters[list.id]
    }

    /// The people project settings draws, or nil until they are read.
    func roster(for project: Project) -> ProjectPeople.Roster? {
        members[project.id]?.roster(projectName: project.name)
    }

    func invitations(in projectId: String) -> [ProjectPeople.Invitation] { members[projectId]?.invitations ?? [] }

    /// Draw what the cache holds, then what the server says.
    func load(_ list: TaskList) async {
        guard let projectId = list.projectId else { return }
        await load(listId: list.id, projectId: projectId)
    }

    func load(_ project: Project) async { await load(listId: nil, projectId: project.id) }

    private func load(listId: String?, projectId: String) async {
        guard ProjectPeople.isOffered else { return }
        await read(listId: listId, projectId: projectId, refresh: false)
        await read(listId: listId, projectId: projectId, refresh: true)
    }

    /// For a comment or chat box on `listIds`: who is in the projects behind them that this person
    /// cannot see, so `@` can offer them (ADEV-1692). Anybody in the project has its people already.
    func loadForMentions(listIds: [String]) async {
        for id in listIds where rosters[id] == nil {
            guard let list = ListService.shared.getList(id: id),
                  ProjectPeople.isUnseen(list, projects: ProjectService.shared.projects) else { continue }
            await readRoster(listId: id, refresh: false)
            await readRoster(listId: id, refresh: true)
        }
    }

    func loadForMentions(taskId: String) async {
        await loadForMentions(listIds: TaskService.shared.tasksById[taskId]?.listIds ?? [])
    }

    private func readRoster(listId: String, refresh: Bool) async {
        struct Answer: Decodable { let roster: ProjectPeople.Roster? }
        guard let answer = try? await core().run(ProjectPeople.rosterCommand(listId: listId, refresh: refresh),
                                                 as: Answer.self), let roster = answer.roster else { return }
        if rosters[listId] != roster { rosters[listId] = roster }
    }

    func read(listId: String?, projectId: String, refresh: Bool) async {
        if let listId { await readRoster(listId: listId, refresh: refresh) }
        if let people = try? await core().run(ProjectPeople.membersCommand(projectId: projectId, refresh: refresh),
                                              as: ProjectPeople.Members.self) {
            if members[projectId] != people { members[projectId] = people }
        } else if !refresh {
            // Not in the project, as far as this device knows.
            members[projectId] = nil
        }
    }

    /// The cache moved: draw the lists already on screen again from it. A change made on another device
    /// comes this way too: the core reads the project's new people first, then says `synced` or, to
    /// somebody on one list only, `list` (ADEV-1640).
    func coreDidChange(_ change: CoreChange) { rereadAll() }

    private func rereadAll() {
        guard !rosters.isEmpty || !members.isEmpty else { return }
        _Concurrency.Task {
            var reread: Set<String> = []
            for id in rosters.keys {
                guard let projectId = ListService.shared.getList(id: id)?.projectId else {
                    rosters[id] = nil
                    continue
                }
                await read(listId: id, projectId: projectId, refresh: false)
                reread.insert(projectId)
            }
            for id in members.keys where !reread.contains(id) {
                await read(listId: nil, projectId: id, refresh: false)
            }
        }
    }

    // MARK: - Changing

    /// Add somebody to the whole project, by address.
    @discardableResult
    func add(email: String, role: String, to projectId: String, from listId: String?) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            let command = ProjectPeople.inviteCommand(projectId: projectId, email: email, role: role)
            #if DEBUG
            if UITestProjectPeople.isOn { return UITestProjectPeople.add(email: email, role: role, to: self.core()) }
            #endif
            try await self.core().run(command)
        }
    }

    @discardableResult
    func setProjectRole(_ role: String, userId: String, in projectId: String, from listId: String?) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            #if DEBUG
            if UITestProjectPeople.isOn { return UITestProjectPeople.setRole(role, userId: userId, to: self.core()) }
            #endif
            try await self.core().run(ProjectPeople.setRoleCommand(projectId: projectId, userId: userId, role: role))
        }
    }

    @discardableResult
    func removeFromProject(userId: String, alsoFromLists: Bool, in projectId: String, from listId: String?) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            #if DEBUG
            if UITestProjectPeople.isOn { return UITestProjectPeople.remove(userId: userId, from: self.core()) }
            #endif
            try await self.core().run(ProjectPeople.removeCommand(projectId: projectId, userId: userId,
                                                                  alsoFromLists: alsoFromLists))
        }
    }

    @discardableResult
    func cancelInvitation(_ id: String, in projectId: String, from listId: String?) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            try await self.core().run(ProjectPeople.cancelInvitationCommand(projectId: projectId, invitationId: id))
        }
    }

    /// Give somebody a role on this list only. For a project member that is a seat of their own.
    @discardableResult
    func setListRole(_ role: String, userId: String, on listId: String, projectId: String) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            try await ListMembershipActions.changeRole(listId: listId, userId: userId, to: role)
        }
    }

    @discardableResult
    func removeFromList(userId: String, on listId: String, projectId: String) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            try await ListMembershipActions.removeMember(listId: listId, userId: userId)
        }
    }

    /// Leave the project. The core drops it and the lists that came only with it.
    @discardableResult
    func leaveProject(_ projectId: String, from listId: String?) async -> Bool {
        await change(listId: listId, projectId: projectId) {
            try await self.core().run(ProjectPeople.leaveCommand(projectId: projectId))
        }
    }

    func clearError(listId: String) { errors[listId] = nil }

    private func change(listId: String?, projectId: String, _ op: () async throws -> Void) async -> Bool {
        let tab = listId ?? projectId
        changing = tab
        errors[tab] = nil
        defer { changing = nil }
        do {
            try await op()
        } catch {
            errors[tab] = ProjectPeople.message(for: error)
            return false
        }
        await reloadLists()
        await read(listId: listId, projectId: projectId, refresh: true)
        // The refresh may have failed after a change that did not: draw what the cache holds.
        await read(listId: listId, projectId: projectId, refresh: false)
        return true
    }

    // MARK: - Previews

    /// projectId → who loses access if it is deleted, read just before its dialog opens.
    private(set) var deletions: [String: ProjectPeople.AccessChange] = [:]

    func readDeletion(of projectId: String) async {
        deletions[projectId] = try? await core().run(ProjectPeople.previewDeletionCommand(projectId: projectId),
                                                     as: ProjectPeople.AccessChange.self)
    }

    func previewDeparture(projectId: String, userId: String?) async -> ProjectPeople.Departure? {
        try? await core().run(ProjectPeople.previewDepartureCommand(projectId: projectId, userId: userId),
                              as: ProjectPeople.Departure.self)
    }

    func previewMove(listId: String, to projectId: String?) async -> ProjectPeople.AccessChange? {
        try? await core().run(ProjectPeople.previewMoveCommand(listId: listId, projectId: projectId),
                              as: ProjectPeople.AccessChange.self)
    }
}

/// Asks before a list moves when somebody gains or loses access by it (spec R6). Where nobody does,
/// or while the feature is off, the list moves at once as it always has.
@MainActor
final class ListMovePrompt: ObservableObject {
    /// The menus' and drops', which cannot hold a dialog of their own; the app's root shows it.
    static let shared = ListMovePrompt()

    struct Ask: Identifiable, Equatable {
        let id = UUID()
        let listId: String
        let projectId: String?
        let title: String
        let detail: String
    }

    /// Waiting for an answer, the first one on screen. A drop can carry several lists.
    @Published private(set) var asks: [Ask] = []

    private let preview: @MainActor (String, String?) async -> ProjectPeople.AccessChange?
    private let move: @MainActor (String, String?) -> Void

    init(preview: (@MainActor (String, String?) async -> ProjectPeople.AccessChange?)? = nil,
         move: (@MainActor (String, String?) -> Void)? = nil) {
        self.preview = preview ?? { listId, projectId in
            guard ProjectPeople.isOffered else { return nil }
            return await ProjectPeopleService.shared.previewMove(listId: listId, to: projectId)
        }
        self.move = move ?? { ListProjectControl.move(listId: $0, to: $1) }
    }

    func request(listId: String, listName: String, to projectId: String?, projectName: String) async {
        guard let change = await preview(listId, projectId), !change.isEmpty else {
            move(listId, projectId)
            return
        }
        let title = projectId == nil
            ? String(format: NSLocalizedString("projects.leave_confirm", comment: ""), listName, projectName)
            : "\(listName) → \(projectName)"
        asks.append(Ask(listId: listId, projectId: projectId, title: title,
                        detail: ProjectPeople.moveDetail(change)))
    }

    func answer(_ ask: Ask, moves: Bool) {
        guard asks.contains(ask) else { return }
        asks.removeAll { $0 == ask }
        if moves { move(ask.listId, ask.projectId) }
    }
}
