//  TaskTitleChips.swift
//  The small outlined labels beside a task's title — won't-do (AITD-496), sync state (AITD-491)
//  and the GitHub issue a task on a GitHub board is (AITD-491). One view for iOS `TaskRowView` and
//  Mac `MacTaskRow` (ADEV-955): each row wrote the same chip and the same three conditions.
//
//  The font comes from the row (`.font` on iOS, `.macFont` on Mac), as `TaskBoardStatusPill`'s
//  does, and the muted colour is passed in because each app resolves its theme its own way.

import SwiftUI

struct TaskTitleChips: View {
    let task: Task
    let muted: Color

    /// What the row draws beside the title, in order. Pure, so the rule is testable without a view.
    enum Chip: Equatable {
        case wontDo
        case sync(labelKey: String)
        case remote(label: String, url: URL)
    }

    static func chips(for task: Task) -> [Chip] {
        var chips: [Chip] = []
        // Closed as won't-do reads differently from done (web's `tasks.wontDoChip`). Nothing
        // draws for a task that was simply completed.
        if ClosedReason.isCanceled(task) { chips.append(.wontDo) }
        // Made on a GitHub board and not all written there yet.
        if let mark = TaskSyncState.mark(for: task) {
            chips.append(.sync(labelKey: TaskSyncState.chipLabelKey(for: mark)))
        }
        // The GitHub issue, `repo#N`; opens it.
        if let label = task.remote?.chipLabel, let url = task.remote?.pageURL {
            chips.append(.remote(label: label, url: url))
        }
        return chips
    }

    var body: some View {
        ForEach(Array(Self.chips(for: task).enumerated()), id: \.offset) { _, chip in
            switch chip {
            case .wontDo:
                TaskTitleChip(label: NSLocalizedString(ClosedReason.chipLabelKey, comment: ""),
                              muted: muted, identifier: "taskRow.wontDoChip")
            case .sync(let labelKey):
                TaskTitleChip(label: NSLocalizedString(labelKey, comment: ""),
                              muted: muted, identifier: "taskRow.syncChip")
            case .remote(let label, let url):
                Link(destination: url) {
                    TaskTitleChip(label: label, muted: muted, identifier: "taskRow.remoteChip")
                }
            }
        }
    }
}

/// One outlined label. Its size is the same on both apps.
struct TaskTitleChip: View {
    let label: String
    let muted: Color
    let identifier: String

    var body: some View {
        Text(verbatim: label)
            .foregroundColor(muted)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(muted.opacity(0.5), lineWidth: 1))
            .accessibilityIdentifier(identifier)
    }
}
