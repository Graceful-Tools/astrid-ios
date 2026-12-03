//  BoardRowsEditing.swift
//  The board rows editor on List Settings' Project & Agents tab (ADEV-541). Which operations it
//  offers is astrid-core's `listSettings` answer (the `boardRows` row's `operations`); which lists
//  are rows, which could be added and whether one more fits is core's `projectBoardRows`; every
//  write is core's `saveProjectBoardRows` through `ProjectBoardRowsService`.

import Foundation

enum BoardRowsEditing {

    /// What one row lets the reader do.
    struct Offer: Equatable {
        var moveUp: Bool
        var moveDown: Bool
        var remove: Bool
    }

    static func offersAdd(operations: [String]) -> Bool {
        operations.contains("add")
    }

    /// A row moves up or down within the board's rows and may be removed, each only when core's
    /// `operations` names it.
    static func offer(for listId: String, in rowIds: [String], operations: [String]) -> Offer {
        let index = rowIds.firstIndex(of: listId)
        let reorder = operations.contains("reorder")
        return Offer(moveUp: reorder && (index.map { $0 > 0 } ?? false),
                     moveDown: reorder && (index.map { $0 < rowIds.count - 1 } ?? false),
                     remove: operations.contains("remove"))
    }

    /// `rowIds` with `listId` swapped with its neighbour; nil when it has none that way.
    static func moving(_ listId: String, up: Bool, in rowIds: [String]) -> [String]? {
        guard let index = rowIds.firstIndex(of: listId) else { return nil }
        let target = up ? index - 1 : index + 1
        guard rowIds.indices.contains(target) else { return nil }
        var moved = rowIds
        moved.swapAt(index, target)
        return moved
    }
}
