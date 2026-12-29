//  MacBoardSelection.swift
//  Astrid for Mac — the board half of ADEV-706 (ADEV-749). A card click goes through the same
//  core `selection` rule as a list row: Shift extends within the card's column (`displayed`), ⌘
//  toggles anywhere on the board (`visible`). The card menu and a drag act on the whole selection.
//  No rule of its own beyond which ids it hands the core.

#if os(macOS)
import AppKit
import AstridCore

enum MacBoardSelection {
    enum Outcome: Equatable {
        /// A plain click: the card opens (or closes) through the existing pop-out path.
        case open
        /// Shift or ⌘ changed the selection.
        case select(TaskSelection)
    }

    static func click(current: Set<String>, ends: TaskSelection, tapped: String, shift: Bool,
                      command: Bool, column: [String], board: [String]) -> Outcome {
        guard shift || command else { return .open }
        let gesture: SelectionGesture = command ? .toggle(id: tapped) : .extend(id: tapped)
        return .select(BulkSelection.step(current: current, ends: ends, gesture,
                                          displayed: column, visible: board))
    }

    /// A click with the modifiers held now, acted on: the list's board, a project's flat board and
    /// its list view (ADEV-1439), where the one column is every row. A nil `onSelectionChange` is a
    /// surface that keeps one open card.
    @MainActor
    static func click(_ id: String, selection: Set<String>, ends: TaskSelection, column: [String],
                      board: [String], flags: NSEvent.ModifierFlags = NSEvent.modifierFlags,
                      onSelectionChange: ((TaskSelection) -> Void)?, open: () -> Void) {
        guard let onSelectionChange else { return open() }
        switch click(current: selection, ends: ends, tapped: id, shift: flags.contains(.shift),
                     command: flags.contains(.command), column: column, board: board) {
        case .open: open()
        case .select(let next): onSelectionChange(next)
        }
    }

    /// The tasks an action on card `id` reaches: the whole selection, in board order, when the card
    /// is part of a multi-selection; otherwise the card alone.
    static func targets(of id: String, selection: Set<String>, board: [String]) -> [String] {
        guard selection.count > 1, selection.contains(id) else { return [id] }
        return board.filter(selection.contains)
    }

    /// A drop on a column, planned for the selection (`selectionPlan`). The drop names no condition,
    /// so a task with nothing to wait on is skipped from Waiting with the banner's one line.
    static func moveAction(columnId: String) -> SelectionPlanAction {
        .moveToColumn(waiting: columnId == "waiting", namesCondition: false)
    }

    static func isSelected(_ id: String, selection: Set<String>) -> Bool { selection.contains(id) }

    /// The card whose details pop-out is open: only when exactly one is selected.
    static func openCard(selection: Set<String>) -> String? {
        selection.count == 1 ? selection.first : nil
    }
}
#endif
