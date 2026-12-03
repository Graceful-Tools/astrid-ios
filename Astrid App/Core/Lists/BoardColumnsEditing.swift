//  BoardColumnsEditing.swift
//  The board columns editor on List Settings' Project & Agents tab (ADEV-540; web
//  `ManageStatusesPanel`). Which operations it offers is astrid-core's `listSettings` answer (the
//  `boardColumns` row's `operations`); which columns there are is core's `listMembers` answer
//  (`statuses`); every write is a core command through `ProjectService`. The board's own rules
//  (names, built-ins) are core's (`astrid_rules::board`), which refuses in the web's words.

import Foundation

/// One editable board column: the three built-ins (renamed or not) and the board's own. Inbox
/// and Done are derived from task state, so core never lists them here.
nonisolated struct BoardColumnStatus: Decodable, Equatable, Identifiable, Sendable {
    /// The column's role, which tasks route by; a rename keeps it.
    let id: String
    let name: String
    /// Ready, Doing or Waiting: renamed per board, never moved or removed.
    let isDefault: Bool

    /// The part of core's `listMembers` answer the editor reads.
    struct Answer: Decodable {
        let statuses: [BoardColumnStatus]
    }

    /// What a write answers (`{ state }`); the editor reads the statuses again after it.
    struct WriteAnswer: Decodable {}
}

enum BoardColumnsEditing {

    /// What one row lets the reader do.
    struct Offer: Equatable {
        var rename: Bool
        var moveUp: Bool
        var moveDown: Bool
        var remove: Bool
    }

    static func offersAdd(operations: [String]) -> Bool {
        operations.contains("add")
    }

    /// A built-in may be renamed only. A custom column moves within the custom columns, which
    /// sit below the built-ins in a fixed order, and may be removed. Each only when core's
    /// `operations` names it.
    static func offer(for status: BoardColumnStatus, in statuses: [BoardColumnStatus],
                      operations: [String]) -> Offer {
        let rename = operations.contains("rename")
        guard !status.isDefault else {
            return Offer(rename: rename, moveUp: false, moveDown: false, remove: false)
        }
        let custom = statuses.filter { !$0.isDefault }
        let index = custom.firstIndex { $0.id == status.id }
        let reorder = operations.contains("reorder")
        return Offer(rename: rename,
                     moveUp: reorder && (index.map { $0 > 0 } ?? false),
                     moveDown: reorder && (index.map { $0 < custom.count - 1 } ?? false),
                     remove: operations.contains("remove"))
    }

    /// A typed name, trimmed; blank is no name at all. Everything else (built-in names,
    /// duplicates, length) is core's to refuse.
    static func newName(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
