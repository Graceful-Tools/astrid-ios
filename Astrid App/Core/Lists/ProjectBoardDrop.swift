//  ProjectBoardDrop.swift
//  What a drop on the project view's board writes (ADEV-751; spec rule 6). A project stores no
//  order of its own: in the flat board a card dropped on another column changes its status and one
//  dropped in its own column changes nothing. Sorted by List, a drop inside the section of a list
//  the card is in writes that list's order, as a lane does on web and Mac.
//
//  The writes themselves are the board's existing doors: `moveToBoardColumn` (the task's own
//  board, the core's `setTaskStatus`) for a status, `dropOnBoard` for a list's order.

import Foundation

enum ProjectBoardDrop: Equatable {
    case none
    case status(columnId: String)
    case reorder(columnId: String, listId: String, index: Int)

    /// `index` is the slot in `column`'s cards, all sections in order, as the column reports it.
    static func plan(task: Task, from currentColumnId: String?, onto column: ProjectViewRule.BoardColumn,
                     at index: Int) -> ProjectBoardDrop {
        let target = column.column.id
        var start = 0
        for section in column.sections {
            let end = start + section.tasks.count
            if index >= start, index <= end, let listId = section.listId,
               (task.listIds ?? []).contains(listId) {
                return .reorder(columnId: target, listId: listId, index: index - start)
            }
            start = end
        }
        return currentColumnId == target ? .none : .status(columnId: target)
    }
}
