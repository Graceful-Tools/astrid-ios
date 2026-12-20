//  BoardCardMetaItemView.swift
//  One item of a board card's meta row (`BoardCardMeta`), drawn by the iOS card (`TaskRowView` on
//  a board card) and the Mac card (`MacBoardCard`) alike (ADEV-955). Each card had its own switch
//  over the items, and the Mac's had drifted: its "In progress · 14m" pill stopped ageing while the
//  board was open, and its escalation note had neither the icon nor the VoiceOver label iOS draws.
//
//  The due label is each platform's own short format, so the card passes it in.

import SwiftUI

struct BoardCardMetaItemView<Due: View>: View {
    enum Density {
        /// iOS: each item sets its own type, as the card always has.
        case comfortable
        /// Mac: every item takes the row's type (`.macFont(.caption2)`) and muted colour.
        case compact
    }

    let item: BoardCardMeta.Item
    let task: Task
    let density: Density
    /// The task id's colour on a comfortable card (the theme palette's muted text); a compact card
    /// takes the row's.
    var muted: Color? = nil
    @ViewBuilder let due: () -> Due

    private var comfortable: Bool { density == .comfortable }

    var body: some View {
        switch item {
        case .identifier(let identifier):
            identifierText(identifier)
                .lineLimit(1)
                .typed(comfortable ? Theme.Typography.subheadline() : nil)
                .accessibilityIdentifier("board.card.taskId")
        case .completedOn(let completedOn):
            // "✓ on Dec 9" (Jon, 2026-11-19). A finished card is only ever in Done.
            CompletedOnPill(text: completedOn)
                .typed(comfortable ? Theme.Typography.subheadline() : nil)
        case .question:
            BoardQuestionBadge(task: task)
                .typed(comfortable ? Theme.Typography.caption2() : nil)
        case .working:
            // "In progress · 14m" or "Waiting to land" (ADEV-723), re-read every minute.
            BoardWorkingLine(task: task, font: comfortable ? Theme.Typography.caption1() : nil)
        case .attention:
            // Why the server escalated the card (`TaskAttention`).
            BoardAttentionLine(task: task, font: comfortable ? Theme.Typography.caption1() : nil)
        case .due:
            due()
        }
    }

    /// The id in the comfortable card's muted colour; a compact card's row colours it.
    @ViewBuilder private func identifierText(_ identifier: String) -> some View {
        if comfortable, let muted {
            Text(identifier).foregroundColor(muted)
        } else {
            Text(identifier)
        }
    }
}

extension View {
    /// The given type, or the surrounding one when nil (a Mac card's row sets it for every item).
    @ViewBuilder func typed(_ font: Font?) -> some View {
        if let font { self.font(font) } else { self }
    }
}
