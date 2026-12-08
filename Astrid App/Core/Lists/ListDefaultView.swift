//  ListDefaultView.swift
//  A list's shared default view — core ADEV-694, Apple ADEV-698.
//
//  Your sort and filters stay yours. An owner or admin can, on purpose, make their current view the
//  list's default; anyone with no view of their own follows it. Spec of record: astrid-core
//  `docs/LIST_DEFAULT_VIEW.md`. Who may is astrid-core's `canSetDefaultView`; this holds no rule of
//  its own beyond reading the list's `followsDefaultView`.
//
//  UI budget (Jon, 2026-12-08): ONE new control in the existing Sort & Filters surface. The reset
//  reuses the existing clear control.

import AstridCore
import Foundation

enum ListDefaultView {

    /// What the existing clear control does on this list.
    enum ClearAction: Equatable {
        /// Delete my own view so I follow the list's default (`returnToListDefaultView`).
        case returnToDefault
        /// Today's clearing: write "no sort, no filters" as my view. A server older than the
        /// default (it never says `followsDefaultView`), and My Tasks, which has no list row.
        case clearFilters
    }

    /// Is `list` a real list row, not My Tasks or another synthesised id?
    private static func hasListRow(_ list: TaskList) -> Bool {
        !list.id.hasPrefix("virtual:")
    }

    /// Offer "make this the default for everyone"? Only to whom core allows, and not while the
    /// person is already looking at the default.
    static func offersMakeDefault(_ list: TaskList, userId: String?) -> Bool {
        guard hasListRow(list), list.followsDefaultView != true else { return false }
        return ListPermissions.access(list, userId: userId).canSetDefaultView
    }

    static func clearAction(for list: TaskList) -> ClearAction {
        hasListRow(list) && list.followsDefaultView != nil ? .returnToDefault : .clearFilters
    }
}
