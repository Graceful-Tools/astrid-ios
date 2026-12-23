//  TaskBoardStatusPill.swift
//  The board-status pill on a list row (AITD-613) — iOS `TaskRowView` and Mac `MacTaskRow`.
//
//  Jon: "red pills for inbox, yellow for waiting, green for ready, another green for doing, and
//  a blue for done." Solid, with white text that reads in every theme, as on web (web ADEV-761;
//  ADEV-1117): the fills are core's `statusFill*` tokens, each dark enough for that text.
//  A board's own custom column is grey. Never drawn on a board card.

import SwiftUI

struct TaskBoardStatusPill: View {
    @ThemedPalette private var palette
    /// The font comes from the row (`.font` on iOS, `.macFont` on Mac), so the pill matches the
    /// date and list chips beside it.
    let status: TaskBoardStatus

    init(status: TaskBoardStatus) { self.status = status }

    static func style(for kind: TaskBoardStatus.Kind, palette: AstridTokens.Palette) -> AstridPill.Style {
        let fill: Color
        switch kind {
        case .inbox: fill = palette.statusFillInbox
        case .waiting: fill = palette.statusFillWaiting
        case .ready: fill = palette.statusFillReady
        case .doing: fill = palette.statusFillDoing
        case .done: fill = palette.statusFillDone
        case .custom: fill = palette.statusFillCustom
        }
        return .solid(fill: fill, text: palette.statusFillText)
    }

    var body: some View {
        AstridPill(text: status.name, style: Self.style(for: status.kind, palette: palette))
            .accessibilityIdentifier("taskRow.boardStatus.\(status.kind.rawValue)")
    }
}
