//  TaskListChips.swift
//  The list chips on a task row's meta line: at most two, then "+N" for the rest. One view for
//  iOS `TaskRowView`, `CompactTaskRow` and Mac `MacTaskRow` (ADEV-955): each wrote the same
//  `prefix(2)` and the same "+N" on its own.
//
//  Which lists get a chip is astrid-core's `listChips` (`chipListsForTaskRow`), asked by the
//  caller. Each app still draws its own chip — iOS a bordered pill with a privacy glyph, the Mac a
//  capsule with the list's icon — so the chip is passed in. The font comes from the row, as
//  `TaskTitleChips`'s does, and the "+N" colour is passed in because each app resolves its theme
//  its own way. The body is the chips themselves, not a stack, so each is its own item in the
//  row's FlowLayout / HStack and the second one can wrap.

import SwiftUI

struct TaskListChips<Chip: View>: View {
    let lists: [TaskList]
    let overflowColor: Color
    @ViewBuilder let chip: (TaskList) -> Chip

    /// How many chips a row draws before folding the rest into "+N".
    static var maxShown: Int { 2 }

    /// The chips a row draws, and how many lists fold into "+N" (0: no "+N"). Pure, so the rule
    /// is testable without a view.
    static func split(_ lists: [TaskList]) -> (shown: [TaskList], overflow: Int) {
        (Array(lists.prefix(maxShown)), max(0, lists.count - maxShown))
    }

    var body: some View {
        let split = Self.split(lists)
        ForEach(split.shown) { list in
            chip(list)
        }
        if split.overflow > 0 {
            Text(verbatim: "+\(split.overflow)")
                .foregroundColor(overflowColor)
                .accessibilityIdentifier("taskRow.listChipsOverflow")
        }
    }
}
