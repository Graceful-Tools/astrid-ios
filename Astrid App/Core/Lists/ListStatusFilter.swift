//  ListStatusFilter.swift
//  Showing only some board states in a list (ADEV-969).
//
//  Jon: "Add task state, multi-select as filter for lists. Ability to show only ideas, ready,
//  doing, or just waiting and ideas." A multi-select over the board's columns — Ideas/Inbox, the
//  built-in states, the board's custom ones and Done — every one ticked until you untick it.
//
//  This is web's rule (astrid-web `lib/status-filter.ts`, ADEV-397) word for word, so the two
//  agree on a stored value: the HIDDEN column ids, comma-separated, with `__inbox__` for a task
//  with no state and `__done__` for a completed one, nil for "show all". A state added to a board
//  later is therefore shown by default.
//
//  Where it is stored: on this device, per person and list (`ListStatusFilterStore`). The server
//  has the field (`filterHiddenStatuses` on the viewer's list view, web ADEV-397), but the apps
//  read and write lists through astrid-core, whose list model does not carry it yet — a value
//  written through it would be dropped on the way. When the core carries it, the store's value is
//  already in the server's shape, and the rule here moves into the core's `rowsForList`.

import Combine
import Foundation

enum ListStatusFilter {

    /// The column of a task with no board state — "Ideas/Inbox". Web's `INBOX_COLUMN_ID`.
    static let inboxColumnId = "__inbox__"
    /// The column of a completed task. Web's `DONE_COLUMN_ID`.
    static let doneColumnId = "__done__"

    private static let builtInRoles = ["ready", "doing", "waiting"]

    /// Which column a task sits in: Done when completed, whatever its role; otherwise its role,
    /// and Inbox when it has none (web `taskColumnId`).
    static func columnId(completed: Bool, statusRole: String?) -> String {
        if completed { return doneColumnId }
        guard let role = statusRole?.trimmingCharacters(in: .whitespaces), !role.isEmpty else {
            return inboxColumnId
        }
        return role
    }

    static func columnId(of task: Task) -> String {
        columnId(completed: task.completed, statusRole: task.statusRole)
    }

    /// Whether `task` is shown: nothing hidden shows everything.
    ///
    /// It narrows what the completion filter lets through, never widens it — hide Done and no
    /// completed task shows; keep only Done and you see the completed tasks "Task Completion"
    /// lets in (by default, the recently completed ones).
    static func matches(_ task: Task, hidden: [String]) -> Bool {
        hidden.isEmpty || !hidden.contains(columnId(of: task))
    }

    /// The hidden ids a stored value names. Tolerant: anything unreadable hides nothing.
    static func parse(_ value: String?) -> [String] {
        guard let value else { return [] }
        var seen = Set<String>()
        return value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The value to store for `hidden`; nil clears it.
    static func format(_ hidden: [String]) -> String? {
        let ids = parse(hidden.joined(separator: ","))
        return ids.isEmpty ? nil : ids.joined(separator: ",")
    }

    /// Tick or untick one column. Unticking the last one shown is "nothing picked", which means
    /// everything (ADEV-969: an empty selection is all states, never an empty list).
    static func toggle(_ columnId: String, hidden: [String], columns: [Column]) -> [String] {
        let next = hidden.contains(columnId) ? hidden.filter { $0 != columnId } : hidden + [columnId]
        let shown = columns.filter { !next.contains($0.id) }
        return shown.isEmpty ? [] : next
    }

    // MARK: - The choices

    struct Column: Identifiable, Equatable {
        let id: String
        let name: String
    }

    /// The board's columns, as the picker offers them: Ideas/Inbox, Ready, Doing, Waiting, the
    /// board's own states in their order, Done. A board's rename of a built-in state (stored in
    /// `customStates` under its role) wins over the app's word, as on the board.
    static func columns(customStates: [ProjectCustomState] = []) -> [Column] {
        var renamed: [String: String] = [:]
        var custom: [(state: ProjectCustomState, index: Int)] = []
        var seen = Set<String>()
        for (index, state) in customStates.enumerated() {
            let role = state.role.trimmingCharacters(in: .whitespaces)
            guard !role.isEmpty, !state.name.isEmpty, seen.insert(role).inserted,
                  role != inboxColumnId, role != doneColumnId else { continue }
            if builtInRoles.contains(role) { renamed[role] = state.name } else { custom.append((state, index)) }
        }
        let ordered = custom.sorted { ($0.state.order ?? $0.index, $0.index) < ($1.state.order ?? $1.index, $1.index) }
        return [Column(id: inboxColumnId, name: L("board.status.inbox"))]
            + builtInRoles.map { Column(id: $0, name: renamed[$0] ?? L("board.status.\($0)")) }
            + ordered.map { Column(id: $0.state.role.trimmingCharacters(in: .whitespaces), name: $0.state.name) }
            + [Column(id: doneColumnId, name: L("board.status.done"))]
    }

    /// The picker's summary: "All states", the one state shown, or "2 of 5 states".
    static func summary(hidden: [String], columns: [Column]) -> String {
        let shown = columns.filter { !hidden.contains($0.id) }
        if hidden.isEmpty || shown.count == columns.count { return L("lists.board_state.all") }
        if shown.count == 1 { return shown[0].name }
        return String(format: L("lists.board_state.shown"), shown.count, columns.count)
    }

    private static func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
}

/// Where each list's board-state filter is kept: this device, per person and list (ADEV-969).
/// See `ListStatusFilter` for why it is not the server's field yet.
@MainActor
final class ListStatusFilterStore: ObservableObject {
    static let shared = ListStatusFilterStore()

    /// Bumped on every change, so a view that reads `hidden(listId:)` draws again.
    @Published private(set) var revision = 0

    private let defaults: UserDefaults
    private let userId: @MainActor () -> String?

    init(defaults: UserDefaults = .standard,
         userId: @escaping @MainActor () -> String? = { AuthManager.shared.userId }) {
        self.defaults = defaults
        self.userId = userId
    }

    /// The column ids hidden in `listId`; empty shows everything.
    func hidden(listId: String) -> [String] {
        ListStatusFilter.parse(defaults.string(forKey: key(listId)))
    }

    func setHidden(_ hidden: [String], listId: String) {
        let value = ListStatusFilter.format(hidden)
        guard value != defaults.string(forKey: key(listId)) else { return }
        if let value { defaults.set(value, forKey: key(listId)) } else { defaults.removeObject(forKey: key(listId)) }
        revision += 1
    }

    /// The columns `list`'s picker offers: its board's, when it is on one.
    static func columns(for list: TaskList, projects: [Project]) -> [ListStatusFilter.Column] {
        let board = list.projectId.flatMap { id in projects.first { $0.id == id } }
        return ListStatusFilter.columns(customStates: board?.customStates ?? [])
    }

    private func key(_ listId: String) -> String {
        "list.hiddenStatuses.\(userId() ?? "anonymous").\(listId)"
    }
}
