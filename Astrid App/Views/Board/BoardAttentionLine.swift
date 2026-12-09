//  BoardAttentionLine.swift
//  Why an Inbox card needs the person it is assigned to (`TaskAttention`): one line under the
//  card. Draws nothing unless the server escalated the task and it is still an open Inbox card.

import SwiftUI

struct BoardAttentionLine: View {
    let task: Task

    var body: some View {
        if let line = TaskAttention.line(for: task) {
            Label(line, systemImage: "exclamationmark.circle")
                .font(Theme.Typography.caption1())
                .foregroundStyle(Theme.warningInk)
                .lineLimit(2)
                .padding(.horizontal, Theme.spacing8)
                .accessibilityLabel(Text(NSLocalizedString("board.card.attention_label", comment: "") + ": " + line))
                .accessibilityIdentifier("board-attention-line")
        }
    }
}

/// A Doing card an agent is on says so, in the attention line's place (ADEV-723, `TaskWorkingLine`):
/// "In progress · 14m", or "Waiting to land · 14m" muted once the session is over. Opening the
/// card lands on the pickup comment, where the device and session are.
struct BoardWorkingLine: View {
    let task: Task
    @ThemedPalette private var palette

    var body: some View {
        // Re-read every minute so the age moves while the board is open.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let line = TaskWorkingLine.line(for: task, now: context.date) {
                Label(line.text, systemImage: line.live ? "circle.fill" : "clock")
                    .font(Theme.Typography.caption1())
                    .foregroundStyle(line.live ? Theme.accent : palette.textMuted)
                    .lineLimit(1)
                    .padding(.horizontal, Theme.spacing8)
                    .accessibilityIdentifier("board-working-line")
            }
        }
    }
}
