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
