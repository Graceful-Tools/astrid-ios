//  ComposerRule.swift
//  What the add-task input shows and does on one surface (ADEV-957; core ADEV-943, `composer`
//  rule, fixture `contracts/fixtures/composer.json`; astrid-web `docs/specs/SHARED_PATTERNS.md` I4).
//
//  One question, one answer: the gate (may this person add here, or only copy), placement,
//  layout, placeholder, the list whose defaults apply, the options sheet's rows in order (with the
//  List row's choices), and what follows a create. A call site names its surface and its list or
//  lists; it does not decide any of these itself.

import AstridCore
import Foundation

enum ComposerRule {
    /// Where the composer is. Raw values are the core's.
    enum Surface: String, Encodable {
        case list, boardColumn, project, projectBoardColumn, share, globalEntry
    }

    /// How much room the surface has.
    enum WidthClass: String, Encodable {
        case compact, regular, wide
    }

    /// One row of the options sheet. Ids are the core's stable ones.
    enum RowId: String, Decodable, Equatable {
        case list, who, priority, due
    }

    enum AfterCreate: String, Decodable, Equatable {
        case openTask, stay
    }

    struct ListPick: Decodable, Equatable {
        let id: String
        let name: String
        let color: String
    }

    struct Row: Decodable, Equatable {
        let id: RowId
        /// The `list` row's choices; nil on the others.
        let choices: [ListPick]?

        init(id: RowId, choices: [ListPick]? = nil) {
            self.id = id
            self.choices = choices
        }
    }

    struct Prompt: Decodable, Equatable {
        let key: String
        let listName: String?
    }

    struct Defaults: Decodable, Equatable {
        /// The list whose defaults the new task takes; nil for My Tasks or an unchosen destination.
        let listId: String?
        /// The board column's status role.
        let statusRole: String?
        /// The List row replaces `listId`, and Who is read again for the list picked.
        let followsPickedList: Bool
    }

    /// The composer, whole.
    struct Composer: Decodable, Equatable {
        let canAdd: Bool
        let copyOnly: Bool
        let placement: String
        let layout: String
        let placeholder: Prompt
        let defaults: Defaults
        let rows: [Row]
        let afterCreate: AfterCreate

        var rowIds: [RowId] { rows.map(\.id) }
        func offers(_ row: RowId) -> Bool { rows.contains { $0.id == row } }
        /// The List row's choices, in the core's order; empty when the row is not drawn.
        var listChoices: [ListPick] { rows.first { $0.id == .list }?.choices ?? [] }
        var opensNewTask: Bool { afterCreate == .openTask }
        var fixedToBottom: Bool { placement == "fixedBottom" }

        /// The List row's choices as the app's lists, in the core's order.
        func listChoices(in lists: [TaskList]) -> [TaskList] {
            let byId = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return listChoices.compactMap { byId[$0.id] }
        }
    }

    struct Viewer: Encodable {
        let userId: String?
    }

    struct Request: Encodable {
        let kind = "composer"
        let surface: Surface
        let list: TaskList?
        let lists: [TaskList]
        /// The projects those lists are in: their people add with no seat on the list (ADEV-1527).
        let projects: [ListPermissions.ProjectSeats]
        let statusRole: String?
        let viewer: Viewer
        let widthClass: WidthClass
    }

    /// Ask the core for the composer on `surface`. `list` is the list the surface is on (nil for
    /// My Tasks and the surfaces with none); `lists` the destinations on offer (a project's lists,
    /// or every list a share or a global entry can file into).
    static func ask(surface: Surface, list: TaskList? = nil, lists: [TaskList] = [],
                    statusRole: String? = nil, currentUserId: String?,
                    widthClass: WidthClass = .compact) throws -> Composer {
        try CoreRules.ask(Request(surface: surface, list: list, lists: lists,
                                  projects: ListPermissions.ProjectSeats.of(lists + [list].compactMap { $0 }),
                                  statusRole: statusRole,
                                  viewer: Viewer(userId: currentUserId), widthClass: widthClass),
                          as: Composer.self)
    }

    /// The gate on a list's own page (ADEV-962): may this person add a task there? For a real
    /// list it is the core composer's `canAdd`. The app's TaskList and its project carry everything
    /// the core's access rule reads (owner, privacy, public type, members and their roles), so this
    /// is the answer `ListPermissions.canAddTasks` gives, from the composer the page draws anyway.
    /// My Tasks and a saved filter have no list of their own (nil or virtual) and always take a
    /// task. The deployment's Bugs & Feedback list takes anyone's, a brand rule the core does not
    /// hold. When the core cannot answer, the list's access does.
    static func mayAdd(on list: TaskList?, currentUserId: String?, feedbackListId: String?) -> Bool {
        guard let list, list.isVirtual != true else { return true }
        if let feedbackListId, list.id == feedbackListId { return true }
        guard let composer = try? ask(surface: .list, list: list, currentUserId: currentUserId) else {
            return ListPermissions.canAddTasks(list, userId: currentUserId)
        }
        return composer.canAdd
    }

    /// The gate where the add bar may file into one of several lists (ADEV-962): a project's bar
    /// or board column with a List row. With choices it is the core's `project` composer, which
    /// takes a task when the person may add to any one of them; with none it is the gate on the
    /// one list (`mayAdd(on:)`), which a list's board column and a one-list project ask too.
    static func mayAdd(on list: TaskList?, choosingFrom lists: [TaskList],
                       currentUserId: String?, feedbackListId: String?) -> Bool {
        guard !lists.isEmpty else {
            return mayAdd(on: list, currentUserId: currentUserId, feedbackListId: feedbackListId)
        }
        if let feedbackListId, lists.contains(where: { $0.id == feedbackListId }) { return true }
        guard let composer = try? ask(surface: .project, lists: lists, currentUserId: currentUserId) else {
            return lists.contains { ListPermissions.canAddTasks($0, userId: currentUserId) }
        }
        return composer.canAdd
    }

    /// The gate for whoever is signed in, on this deployment: what a view asks before it draws an
    /// add bar. A view that may not add draws none (hidden silently, ADEV-962).
    @MainActor static func viewerMayAdd(on list: TaskList?, choosingFrom lists: [TaskList] = []) -> Bool {
        mayAdd(on: list, choosingFrom: lists, currentUserId: AuthManager.shared.userId,
               feedbackListId: ServerCapabilityService.shared.capabilities.brand.feedbackListId)
    }

    /// The global entry's composer (ADEV-962): the Mac ⌥Space window, which files into any list.
    /// Every real list is a destination on offer; a saved filter is not one, so it is never sent.
    /// The core narrows the rest to the lists this person may add to. No pick is My Tasks
    /// (`defaults.listId` nil), and a create opens the new task.
    static func globalEntry(lists: [TaskList], currentUserId: String?,
                            widthClass: WidthClass = .regular) throws -> Composer {
        try ask(surface: .globalEntry, lists: lists.filter { $0.isVirtual != true },
                currentUserId: currentUserId, widthClass: widthClass)
    }

    /// The share extension's composer (ADEV-962), asked here because the extension cannot reach
    /// the core: every real list is on offer, and the core narrows them to the ones this person
    /// may add to. The app leaves the answer in the App Group for the extension to draw.
    static func shareComposer(lists: [TaskList], currentUserId: String?) throws -> SharedComposer {
        let composer = try ask(surface: .share, lists: lists.filter { $0.isVirtual != true },
                               currentUserId: currentUserId, widthClass: .compact)
        return SharedComposer(
            rows: composer.rowIds.map(\.rawValue),
            lists: composer.listChoices.map { .init(id: $0.id, name: $0.name, color: $0.color) },
            defaultListId: composer.defaults.listId)
    }

    /// Asks for the share composer and leaves it in the App Group; a sign-out (no person) clears
    /// it. When the core cannot answer, the last good answer stays.
    @MainActor static func publishShareComposer(lists: [TaskList], currentUserId: String?,
                                                to shares: ShareDataManager = .shared) {
        guard currentUserId != nil else { shares.clearComposer(); return }
        guard let composer = try? shareComposer(lists: lists, currentUserId: currentUserId) else { return }
        try? shares.saveComposer(composer)
    }
}
