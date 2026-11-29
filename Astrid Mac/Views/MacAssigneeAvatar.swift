//  MacAssigneeAvatar.swift
//  Astrid for Mac — assignee avatar for task rows (Task 942e49df).
//
//  Mirrors iOS TaskRowView: a task assigned to SOMEONE ELSE shows that person's avatar (with a
//  priority-colored border) in place of the completion checkbox, so shared-list ownership is
//  scannable. Own/unassigned tasks keep the checkbox. Pure decision helper is unit-tested.

#if os(macOS)
import SwiftUI

enum MacAssignee {
    /// Show the assignee avatar (instead of the checkbox) only when the task is assigned to a
    /// user OTHER than the current one — matches iOS/web.
    /// Delegates to the SHARED rule rather than restating it.
    ///
    /// Two spellings of "whose face goes on this task" is how the Mac and the phone start
    /// disagreeing about the same task (task 132d7b3f).
    ///
    /// Never on a completed task: that is the checked box whoever holds it (ADEV-147).
    static func showsAvatar(assigneeId: String?,
                            currentUserId: String?,
                            completed: Bool) -> Bool {
        // A list row's answer: `MacTaskRow` is the only caller. The board card asks through
        // `MacLeadingControlButton` with its own surface (ADEV-455).
        if case .avatar = TaskLeadingControl.kind(assigneeId: assigneeId,
                                                  currentUserId: currentUserId,
                                                  completed: completed,
                                                  surface: .listRow) { return true }
        return false
    }
}

struct MacAssigneeAvatar: View {
    let user: User
    let priority: Task.Priority
    var size: CGFloat = 20
    /// A repeating task borders the photo with the repeat arrows instead of the priority
    /// outline — the photo stays this same size (AITD-602, AITD-606, AITD-612).
    var repeating: Bool = false

    var body: some View {
        Group {
            if repeating {
                RepeatFramedMark(priority: priority, controlSize: size) { photo }
            } else {
                photo
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.25))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.25)
                            .stroke(MacTaskVisuals.priorityColor(priority), lineWidth: 2)
                    )
            }
        }
        .help(String(format: NSLocalizedString("mac.assigned_to", comment: ""), user.displayName))
    }

    /// The photo, or initials while it loads. Unsized and unclipped: the square and the repeat
    /// frame each give it their own shape.
    @ViewBuilder private var photo: some View {
        if let s = user.cachedImageURL, let url = URL(string: s) {
            CachedAsyncImage(url: url) { img in
                img.resizable().aspectRatio(contentMode: .fill)
            } placeholder: { initials }
        } else {
            initials
        }
    }

    private var initials: some View {
        ZStack {
            Rectangle().fill(Theme.accent)
            Text(user.initials)
                .macFont(.system(size: size * 0.5,
                                 weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

/// Nobody assigned: "U" in the priority square, or inside the repeat arrows when the task repeats
/// (AITD-606) — the row and the detail panel both draw it from here.
struct MacUnassignedMark: View {
    let priority: Task.Priority
    var size: CGFloat
    var repeating: Bool = false

    var body: some View {
        if repeating {
            RepeatFramedMark(priority: priority, controlSize: size) { glyph }
        } else {
            glyph
                .frame(width: size, height: size)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall)
                    .stroke(MacTaskVisuals.priorityColor(priority), lineWidth: 1.5))
        }
    }

    private var glyph: some View {
        Text(TaskLeadingControl.unassignedGlyph)
            .macFont(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTaskVisuals.priorityColor(priority))
    }
}
#endif
