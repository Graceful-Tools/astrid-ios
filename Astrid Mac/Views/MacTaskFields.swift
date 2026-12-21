//  MacTaskFields.swift
//  Astrid for Mac — which fields a task's editor shows, and what a list pick means.
//
//  Stated as data, apart from the view, for the usual reason: "the board renders
//  the detail's fields" is a claim a test can hold, whereas a second SwiftUI
//  body that happens to look similar is not.

#if os(macOS)
import CoreGraphics
import Foundation

/// A row in the task's field block.
enum MacTaskFieldRow: Equatable {
    case title
    case when
    case lists
    case description

    /// Rows only in LIST mode. In project mode the leading control depicts both, so a row
    /// restating them spends panel width saying it twice (task 42013da7).
    case priority
    case assignee

    /// The board column, in LIST mode, and only for a task that actually has one (AITD-327).
    case projectState

    /// "Waiting on" — the tasks this one is blocked by, on a board only, in BOTH display modes
    /// (AITD-430; web AWTD-1002). After Lists and the board-state row, never interleaved.
    case blockers

    /// The previous / next occurrence of a repeating task on a board that spawns (AITD-491).
    /// Only for a task in such a chain; after "Waiting on", in both display modes.
    case occurrences

    /// The Mac's name for a shared field, so `MacTaskFields.rows` can build list mode straight
    /// from `TaskDetailFieldOrder.listMode` (task c8a1ff51).
    nonisolated init(_ field: TaskDetailField) {
        switch field {
        case .assignee: self = .assignee
        case .when:     self = .when
        case .priority: self = .priority
        case .lists:    self = .lists
        }
    }
}

/// Is a task's detail view-only on the Mac (ADEV-1049)? The answer iOS's iPhone list and iPad
/// panel give — `ListPermissions.isTaskDetailReadOnly` — with the Mac's own words for where the
/// user is: the sidebar selection, My Tasks' virtual id, and the public lists it browses. A public
/// list the user is not a member of is what iOS calls viewing from featured.
enum MacTaskDetailAccess {
    static func isReadOnly(_ task: Task, selectedListId: String?, myTasksId: String,
                           lists: [TaskList], publicLists: [TaskList], userId: String?) -> Bool {
        let member = selectedListId.flatMap { id in lists.first { $0.id == id } }
        let browsed = member == nil ? selectedListId.flatMap { id in publicLists.first { $0.id == id } } : nil
        return ListPermissions.isTaskDetailReadOnly(task, viewing: member ?? browsed, knownLists: lists,
                                                    isViewingFromFeatured: browsed != nil,
                                                    isMyTasks: selectedListId == myTasksId,
                                                    userId: userId)
    }
}

/// The one rule for committing a title edit, wherever it is typed — the detail's title row and
/// the open board card's (AITD-471).
enum MacTaskTitleEdit {
    /// The title to write, or nil for no write: unchanged, or blank (a title is never emptied).
    static func titleToSave(draft: String, current: String) -> String? {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == current ? nil : trimmed
    }
}

enum MacTaskFields {

    /// The rows, in order. `showsTitle` is false for the board's inline card
    /// editor, which already draws the title on the card face.
    ///
    /// The order comes from `TaskDetailFieldOrder.listMode` — Who, Date, Priority,
    /// Lists — because the ask was CONTINUITY across the phone, the Mac and web (task c8a1ff51).
    /// This used to be `[.priority, .assignee] + [.when, .lists]`, and iOS independently used
    /// the same wrong order: the same mistake twice, which is what two views deciding for
    /// themselves produces. Derived rather than restated, so a change to the shared list
    /// reaches the Mac without anyone remembering to come here.
    /// - Parameter isInProject: whether this task has a board column at all (AITD-327). The
    ///   detail shows a state row only when it does — see the note on `.projectState` below.
    /// - Parameter hasOccurrenceLinks: whether `TaskOccurrences.links` found a previous or next
    ///   occurrence (AITD-491). The row is a pair of links, so with neither there is no row.
    /// - Parameter refused: the controls the task's lists refuse (`TaskCapabilities.refused`).
    ///
    /// No task id row: the id is in the header's title, "<id> Details", as on iOS (AITD-647,
    /// ADEV-60).
    /// - Parameter isReadOnly: the detail is view-only for this user (`MacTaskDetailAccess`,
    ///   ADEV-1049). iOS's view-only detail draws no Who, Priority or board-state control, a When
    ///   row only for a date that exists, and a description only when there is one; so does this.
    ///   "Waiting on" stays on a board, because existing blockers still read — the row hides
    ///   itself while it has none (`MacTaskBlockersRow`, the same rule iOS's row asks).
    static func rows(showsTitle: Bool,
                     isInProject: Bool = false,
                     hasOccurrenceLinks: Bool = false,
                     refused: Set<TaskCapabilities.Control> = [],
                     isReadOnly: Bool = false,
                     hasDueDate: Bool = true,
                     hasDescription: Bool = true) -> [MacTaskFieldRow] {
        let offered = rowsAccepted(showsTitle: showsTitle, isInProject: isInProject,
                                   hasOccurrenceLinks: hasOccurrenceLinks, refused: refused,
                                   isReadOnly: isReadOnly)
        guard isReadOnly else { return offered }
        return offered.filter { row in
            switch row {
            case .priority, .assignee: return false
            case .when: return hasDueDate
            case .description: return hasDescription
            default: return true
            }
        }
    }

    private static func rowsAccepted(showsTitle: Bool, isInProject: Bool, hasOccurrenceLinks: Bool,
                                     refused: Set<TaskCapabilities.Control>,
                                     isReadOnly: Bool) -> [MacTaskFieldRow] {
        // A board that refuses a priority or date write does not get the control (AITD-491).
        // Mapped case by case, not by "priority, else .when": `refused` also carries controls
        // that are not rows here, and folding one of those into `.when` would hide the date row
        // on a board that accepts dates.
        let hidden: Set<MacTaskFieldRow> = Set(refused.compactMap { control in
            switch control {
            case .priority: return .priority
            case .dueDate: return .when
            case .privateTasks: return nil   // no row of its own in this editor
            }
        })
        return rowsOffered(showsTitle: showsTitle, isInProject: isInProject,
                           hasOccurrenceLinks: hasOccurrenceLinks,
                           isReadOnly: isReadOnly).filter { !hidden.contains($0) }
    }

    private static func rowsOffered(showsTitle: Bool, isInProject: Bool,
                                    hasOccurrenceLinks: Bool, isReadOnly: Bool) -> [MacTaskFieldRow] {
        let leading: [MacTaskFieldRow] = showsTitle ? [.title] : []
        // The rule is iOS's and web's (`TaskBlockers.showsRow`). Blockers are loaded by the row
        // itself, so here an editor gets the empty row (the way to add the first blocker) and a
        // reader gets the row a blocker would show in; `MacTaskBlockersRow` asks the same rule
        // again once it knows, and draws nothing for a reader with none (ADEV-1049).
        let blockers: [MacTaskFieldRow] = TaskBlockers.showsRow(
            isInProject: isInProject, isReadOnly: isReadOnly, hasBlockers: isReadOnly) ? [.blockers] : []
        let occurrences: [MacTaskFieldRow] = hasOccurrenceLinks ? [.occurrences] : []
        // Board state gets a row when the task is in a project (AITD-327), and the
        // reasoning behind that lives with the rule in `TaskDetailProjectStateRow`. It was
        // spelled here until iOS needed the same row (AITD-332): the phone would have spelled it
        // a second time, and a layout question each platform answers for itself is exactly what
        // the shared field order above exists to prevent.
        //
        // A reader gets no row: iOS's view-only detail hides it rather than offering chips that
        // cannot write (ADEV-1049).
        let state: [MacTaskFieldRow] = TaskDetailProjectStateRow.isVisible(
            isInProject: isInProject, isReadOnly: isReadOnly)
            ? [.projectState] : []
        return leading + TaskDetailFieldOrder.listMode.map(MacTaskFieldRow.init) + state + blockers
            + occurrences + [.description]
    }

    /// Every field the editor shows is one the user can change. The Lists row
    /// used to fail this: it drew chips from the task and a dash when empty,
    /// with no control attached — which is what "list selecting isn't working"
    /// turned out to mean.
    ///
    /// For a reader (ADEV-1049) none is: every row draws as text, as iOS's view-only detail does.
    static func isEditable(_ row: MacTaskFieldRow, isReadOnly: Bool = false) -> Bool {
        // Every field row, without exception. Priority and assignee used to return false here
        // because they were not rows at all; now that list mode shows them, a false would
        // ship exactly the read-only row the Lists bug was about.
        !isReadOnly
    }

    /// Picking a list toggles the task's membership of it. Multi-select: a task
    /// can live in several lists, and leaving every one of them (My Tasks only)
    /// is a legal state.
    ///
    /// Order is preserved on add so the chips don't reshuffle when you add one.
    static func toggling(listId: String, in current: [String]) -> [String] {
        current.contains(listId) ? current.filter { $0 != listId } : current + [listId]
    }

    /// What the description row shows when it is not being edited.
    ///
    /// A description of only whitespace is not a description — it has to fall
    /// back to the prompt, or the row renders as a blank clickable gap with
    /// nothing telling you what it is.
    enum DescriptionDisplay: Equatable {
        case body(String)
        case placeholder
    }

    static func descriptionDisplay(_ text: String) -> DescriptionDisplay {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .placeholder : .body(text)
    }

    /// Gap between the chips on the When row.
    ///
    /// Was 10, which read as a gulf between the date and the time and cost the
    /// row width it did not have — enough to push a chip onto a second line that
    /// would otherwise have fitted.
    static var chipSpacing: CGFloat { 5 }

    /// How tightly the fields are packed. A board card is a ~250pt column; the
    /// detail is a 380pt panel. One view, two densities — not two views.
    enum Density {
        case detail
        case boardCard

        var rowSpacing: CGFloat {
            switch self {
            // 16, not 10: at 10 the rows read as one block rather than as separate fields —
            // "too squashed together" (Jon, 2026-08-18). The board card stays tight, because a
            // ~250pt column cannot spend the height.
            case .detail: return 16
            case .boardCard: return 6
            }
        }

        var padding: CGFloat {
            switch self {
            case .detail: return 0      // the Form supplies its own
            case .boardCard: return 10
            }
        }
    }
}

/// What the popover behind the leading control offers.
///
/// The leading control already depicts priority (its colour) and assignee (its
/// photo), so those are the two things it should let you set — plus completing
/// the task, which is what the control does when you click it on a row. iOS
/// reached this conclusion first (42013da7); this is the Mac inheriting it.
enum MacLeadingPickerSection: Equatable {
    case priority
    case assignee
    /// The task's board column — Ready / Doing / Waiting, stored as `statusRole`.
    case projectState
    case complete
}

enum MacLeadingPicker {

    /// What the popover behind the leading control offers.
    ///
    /// Board state is offered on a BOARD CARD (task f9d7ed42) — the card's column is the one
    /// thing on screen about to change — and for SOMEONE ELSE'S TASK (AITD-375), where the popover
    /// is the only thing a tap gives you. Your own task's detail panel leaves it out: priority
    /// and assignee are rows of their own there, and so is board state when it is on a board.
    ///
    /// A GITHUB BOARD with no Priority field refuses the write (AITD-491), so `refused`
    /// (`TaskCapabilities.refused`) leaves the section out — the same answer the detail row gets.
    static func sections(surface: TaskLeadingControlSurface = .detail,
                         assigneeId: String? = nil,
                         currentUserId: String? = nil,
                         refused: Set<TaskCapabilities.Control> = []) -> [MacLeadingPickerSection] {
        // The SHARED rule, so the Mac and the phone cannot offer different choices for one task.
        let sections: [MacLeadingPickerSection] =
            TaskLeadingControl.pickerShowsProjectState(surface: surface,
                                                       assigneeId: assigneeId,
                                                       currentUserId: currentUserId)
            ? [.priority, .assignee, .projectState, .complete]
            : [.priority, .assignee, .complete]
        return refused.contains(.priority) ? sections.filter { $0 != .priority } : sections
    }
}
#endif
