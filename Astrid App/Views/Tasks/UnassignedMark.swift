//  UnassignedMark.swift
//  Nobody's task: "U" in the priority square, or inside the repeat arrows when it repeats
//  (42013da7, AITD-602). The task row, the task detail and quick add all draw it from here, so
//  the same state cannot look three ways (ADEV-807). Whether to draw it is
//  `TaskLeadingControl.kind` / `draftKind`, never decided here. The Mac's is `MacUnassignedMark`.

#if os(iOS)
import SwiftUI

struct UnassignedMark: View {
    let priority: Task.Priority
    var repeating: Bool = false

    var body: some View {
        if repeating {
            RepeatFramedMark(priority: priority) { glyph }
        } else {
            glyph
                .frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(priorityColor, lineWidth: 2))
        }
    }

    private var glyph: some View {
        Text(TaskLeadingControl.unassignedGlyph)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(priorityColor)
    }

    private var priorityColor: Color {
        switch priority {
        case .none: return Theme.priorityNone
        case .low: return Theme.priorityLow
        case .medium: return Theme.priorityMedium
        case .high: return Theme.priorityHigh
        }
    }
}
#endif
