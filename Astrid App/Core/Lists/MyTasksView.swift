//  MyTasksView.swift
//  My Tasks' sort and filters in a list's shape (ADEV-1556), so its Sort & Filters sheet draws the
//  rows a list's does (`ListSortFilterChoices`), on iPhone, iPad and Mac. The rows are the core's
//  answer for its My Tasks list: every filter a list has but Who, which is what My Tasks is, and
//  "Assigned to me by others" (ADEV-1744).

import Foundation

extension MyTasksPreferences {
    /// These preferences as the core reads a list's sort and filters. A list has one priority; My
    /// Tasks saved several once, and its form shows the first. All four is no filter.
    var asList: TaskList {
        var view = TaskList(id: ListRowsModel.myTasksId, name: "")
        view.sortBy = sortBy
        view.filterCompletion = filterCompletion
        view.filterDueDate = filterDueDate
        let priorities = filterPriority ?? []
        view.filterPriority = Set(priorities) == [0, 1, 2, 3] ? "all" : priorities.first.map(String.init) ?? "all"
        view.filterAssignedBy = filterAssignedBy
        view.filterHiddenStatuses = filterHiddenStatuses
        view.filterRepeating = filterRepeating
        view.filterInLists = filterInLists
        view.includeAssigned = includeAssigned
        return view
    }

    /// These preferences with `patch` written over them; nil clears a filter. A cleared one is saved
    /// as its "off" value, because the account keeps a field that is not said. A field My Tasks does
    /// not have is dropped.
    func applying(_ patch: SortFilterPatch) -> MyTasksPreferences {
        var prefs = self
        for (field, value) in patch {
            let value = value ?? field.off ?? ""
            switch field {
            case .sortBy: prefs.sortBy = value
            case .filterCompletion: prefs.filterCompletion = value
            case .filterDueDate: prefs.filterDueDate = value
            case .filterPriority: prefs.filterPriority = Int(value).map { [$0] } ?? []
            case .filterAssignedBy: prefs.filterAssignedBy = value
            case .filterHiddenStatuses: prefs.filterHiddenStatuses = value
            case .filterRepeating: prefs.filterRepeating = value
            case .filterInLists: prefs.filterInLists = value
            case .includeAssigned: prefs.includeAssigned = value
            default: break
            }
        }
        return prefs
    }

    /// The rows of My Tasks' Sort & Filters, set as it is saved now. "In lists" names any of `lists`,
    /// Assigned by anyone on them.
    func sortFilterRows(lists: [TaskList], people: [User]) -> [ListSortFilterChoices.Row] {
        ListSortFilterChoices.listRows(asList, lists: lists, projects: [], people: people, policyStated: false)
    }
}

extension MyTasksPreferencesService {
    /// Save what a Sort & Filters row wrote; the rest stays as it is saved.
    func save(_ patch: SortFilterPatch) {
        let updated = preferences.applying(patch)
        _Concurrency.Task { await updatePreferences(updated) }
    }
}
