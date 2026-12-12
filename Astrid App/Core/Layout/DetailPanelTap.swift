//  DetailPanelTap.swift
//  What a tap on a task row or board card does to the detail panel (ADEV-861).
//
//  On iPad a tap opens the task in the panel beside it, tapping the open task again closes it, and
//  tapping another task switches the panel to that one. iPhone, and an iPad set to push, push the
//  full-screen detail instead. A list's rows, a list's board, a project's rows and a project's board
//  all ask this, so none of them can mean something different by the same tap.

enum DetailPanelTap {

    enum Outcome: Equatable {
        /// The panel's new selection: the tapped task's id, or nil when the tap closed it.
        case panel(String?)
        /// Push the full-screen detail.
        case push
    }

    static func outcome(current: String?, tapped: String, splitLayout: Bool, forcePush: Bool) -> Outcome {
        switch BoardCardCallout.route(splitLayout: splitLayout, forcePush: forcePush) {
        case .panel: return .panel(BoardCardCallout.toggle(current: current, tapped: tapped))
        case .push: return .push
        }
    }

    /// The panel's selection after a `.panel` outcome: the tapped task, or nothing.
    static func selection(after outcome: Outcome, tapped: Task) -> Task? {
        if case .panel(let id) = outcome, id == tapped.id { return tapped }
        return nil
    }
}
