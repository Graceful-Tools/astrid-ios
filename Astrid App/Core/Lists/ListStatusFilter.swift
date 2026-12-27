//  ListStatusFilter.swift
//  Showing only some board states in a list (ADEV-969, ADEV-993).
//
//  Jon: "Add task state, multi-select as filter for lists. Ability to show only ideas, ready,
//  doing, or just waiting and ideas." A multi-select over the board's columns — Ideas/Inbox, the
//  built-in states, the board's custom ones and Done — every one ticked until you untick it.
//
//  The value is web's (astrid-web `lib/status-filter.ts`, ADEV-397): the list's
//  `filterHiddenStatuses`, the HIDDEN column ids, comma-separated, with `__inbox__` for a task with
//  no state and `__done__` for a completed one, nil for "show all". A state added to a board later
//  is therefore shown by default. It is this person's view of the list, saved on the server like
//  the other filters (`ListService.setHiddenStatuses`, through `ListSettingsPayload`), and the
//  core applies it — `rowsForList` and the board's cards (astrid-core ADEV-993,
//  `contracts/fixtures/status-filter.json`). What is left here is the picker: its choices, its
//  summary and its toggle.
//
//  ADEV-969 kept the value on the device, while the core could not carry it.
//  `ListStatusFilterDeviceValues` moves each of those up to its list once.

import Foundation

enum ListStatusFilter {

    /// The column of a task with no board state — "Ideas/Inbox". Web's `INBOX_COLUMN_ID`.
    static let inboxColumnId = "__inbox__"
    /// The column of a completed task. Web's `DONE_COLUMN_ID`.
    static let doneColumnId = "__done__"

    private static let builtInRoles = ["ready", "doing", "waiting"]

    /// The column ids `list` hides; empty shows everything.
    static func hidden(in list: TaskList?) -> [String] {
        parse(list?.filterHiddenStatuses)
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

    /// The columns `list`'s picker offers: its board's, when it is on one.
    static func columns(for list: TaskList, projects: [Project]) -> [Column] {
        let states = list.projectId.flatMap { BoardColumnStates.of(projectId: $0, projects: projects, lists: [list]) }
        return columns(customStates: states ?? [])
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

/// The board-state filters ADEV-969 kept on this device, per person and list, before the core
/// carried the list's `filterHiddenStatuses` (ADEV-993). Each is moved up to its list once: sent
/// when the list holds no value of its own, and forgotten either way — a value already on the
/// server (set on web, or on another device) wins over this device's older copy.
struct ListStatusFilterDeviceValues {
    let defaults: UserDefaults
    let userId: String?

    /// ADEV-969's key: `list.hiddenStatuses.<userId>.<listId>`.
    static let prefix = "list.hiddenStatuses."

    /// The value each list should be given, by list id, for the lists in `lists` this person has a
    /// device value for. Every device value for one of those lists is forgotten here, so it moves
    /// once; one for a list not in `lists` (not synced yet) waits for it.
    func takeMoves(lists: [TaskList]) -> [String: String] {
        guard let userId, !userId.isEmpty else { return [:] }
        let mine = Self.prefix + userId + "."
        let byId = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var moves: [String: String] = [:]
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(mine) {
            let listId = String(key.dropFirst(mine.count))
            guard let list = byId[listId] else { continue }
            let stored = ListStatusFilter.format(ListStatusFilter.parse(defaults.string(forKey: key)))
            defaults.removeObject(forKey: key)
            if let stored, ListStatusFilter.hidden(in: list).isEmpty {
                moves[listId] = stored
            }
        }
        return moves
    }
}
