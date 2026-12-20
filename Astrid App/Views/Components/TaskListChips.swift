//  TaskListChips.swift
//  The list chips on a task row's meta line: at most two, then "+N" for the rest. One view for
//  iOS `TaskRowView`, `CompactTaskRow` and Mac `MacTaskRow` (ADEV-955): each wrote the same
//  `prefix(2)` and the same "+N" on its own.
//
//  Which lists get a chip is astrid-core's `listChips` (`chipListsForTaskRow`), asked by the
//  caller. Each app still draws its own chip shape — iOS a bordered pill, the Mac a capsule — so
//  the chip is passed in; both put `TaskListChipIcon` in it. The font comes from the row, as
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

/// The icon at the front of a list chip, for iOS `TaskRowView` and Mac `MacTaskRow` (ADEV-955).
/// The Mac row used to draw the list's image here and iOS a glyph; divergences follow iOS. A tag
/// (label, milestone, sprint) draws its own glyph (AITD-506); a list's glyph follows its privacy.
/// The size is the row's, since iOS and the Mac rows use different type scales.
struct TaskListChipIcon: View {
    enum Kind: Equatable {
        case tag(String)
        case publicList
        case shared
        case privateList

        var symbolName: String {
            switch self {
            case .tag(let symbol): return symbol
            case .publicList: return "globe"
            case .shared: return "person.2"
            case .privateList: return "number"
            }
        }
    }

    let list: TaskList
    let size: CGFloat

    /// Which icon a list's chip draws. Pure, so the rule is testable without a view.
    static func kind(of list: TaskList) -> Kind {
        if let tagSymbol = list.tagSymbolName { return .tag(tagSymbol) }
        if list.privacy == .PUBLIC { return .publicList }
        if let members = list.listMembers, members.count > 1 { return .shared }
        return .privateList
    }

    var body: some View {
        let kind = Self.kind(of: list)
        Image(systemName: kind.symbolName)
            .font(.system(size: size))
            .foregroundColor(color(for: kind))
    }

    private func color(for kind: Kind) -> Color {
        switch kind {
        case .publicList: return .green
        case .shared: return Theme.accent
        case .tag, .privateList: return Color(hex: list.displayColor) ?? Theme.accent
        }
    }
}
