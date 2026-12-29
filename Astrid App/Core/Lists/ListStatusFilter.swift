//  ListStatusFilter.swift
//  The stored form of the board states a view hides (ADEV-969, ADEV-993).
//
//  The value is web's (astrid-web `lib/status-filter.ts`, ADEV-397): `filterHiddenStatuses`, the
//  HIDDEN column ids, comma-separated, with `__inbox__` for a task with no state and `__done__` for
//  a completed one, nil for "show all". A state added to a board later is therefore shown by
//  default. It is this person's view of the list or project, saved on the server like the other
//  filters. The core applies it, and since ADEV-1451 also answers the picker: its choices, its
//  summary and what each tap writes (`ListSortFilterChoices`).
//
//  ADEV-969 kept the value on the device, while the core could not carry it.
//  `ListStatusFilterDeviceValues` moves each of those up to its list once; the parsing here is its.

import Foundation

enum ListStatusFilter {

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
            if let stored, ListStatusFilter.parse(list.filterHiddenStatuses).isEmpty {
                moves[listId] = stored
            }
        }
        return moves
    }
}
