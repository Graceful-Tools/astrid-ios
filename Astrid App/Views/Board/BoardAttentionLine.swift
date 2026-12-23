//  BoardAttentionLine.swift
//  Why an Inbox card needs the person it is assigned to (`TaskAttention`), as an item on the card's
//  meta row with the id (ADEV-743: never a line under the card). Draws nothing unless the server
//  escalated the task and it is still an open Inbox card.

import SwiftUI

/// A light grey pill with dark amber text, the same in every theme (Jon, ADEV-1117: "Maybe on white
/// or light grey pill?"). It was Light's amber on whatever card it sat on, unreadable on a dark one.
struct BoardAttentionLine: View {
    static let style = AstridPill.Style.solid(fill: AstridTokens.light.pillBg, text: AstridTokens.light.warningInk)

    let task: Task
    /// Its type; nil takes the surrounding one (the Mac card's row, ADEV-955).
    var font: Font? = Theme.Typography.caption1()

    var body: some View {
        if let line = TaskAttention.line(for: task) {
            AstridPill(text: line, style: Self.style)
                .typed(font)
                .accessibilityLabel(Text(NSLocalizedString("board.card.attention_label", comment: "") + ": " + line))
                .accessibilityIdentifier("board-attention-line")
        }
    }
}

/// A Doing card an agent is on says so on its meta row (ADEV-723, ADEV-743; `TaskWorkingLine`):
/// "In progress · 14m", or "Waiting to land · 14m" muted once the session is over. Opening the
/// card lands on the pickup comment, where the device and session are.
/// A solid blue pill with white text in every theme (ADEV-753: blue text on a dark card was hard to
/// read). The words say whether the session is still live.
struct BoardWorkingLine: View {
    static let style = AstridPill.Style.solid(fill: Theme.accent, text: Theme.accentText)

    let task: Task
    /// Its type; nil takes the surrounding one (the Mac card's row, ADEV-955).
    var font: Font? = Theme.Typography.caption1()

    var body: some View {
        // Re-read every minute so the age moves while the board is open.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let line = TaskWorkingLine.line(for: task, now: context.date) {
                AstridPill(text: line.text, style: Self.style)
                    .typed(font)
                    .accessibilityIdentifier("board-working-line")
            }
        }
    }
}
