//  SortFilterField.swift
//  One field a Sort & Filters form writes, for a list and for a project alike (ADEV-1440,
//  ADEV-1451), named as the core and the server name it. Open, not an enum: a filter a newer core
//  offers has a row, and is saved, under the core's own name.

import Foundation

nonisolated struct SortFilterField: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    static let sortBy = Self(rawValue: "sortBy")
    static let filterCompletion = Self(rawValue: "filterCompletion")
    static let filterAssignee = Self(rawValue: "filterAssignee")
    static let filterDueDate = Self(rawValue: "filterDueDate")
    static let filterPriority = Self(rawValue: "filterPriority")
    static let filterAssignedBy = Self(rawValue: "filterAssignedBy")
    static let filterHiddenStatuses = Self(rawValue: "filterHiddenStatuses")
    static let filterRepeating = Self(rawValue: "filterRepeating")
    static let filterInLists = Self(rawValue: "filterInLists")

    /// The fields `TaskList` holds.
    static let onAList: [Self] = [.sortBy, .filterCompletion, .filterAssignee, .filterDueDate, .filterPriority,
                                  .filterAssignedBy, .filterHiddenStatuses, .filterRepeating, .filterInLists]

    /// The value that sorts automatically, or filters nothing; nil where nothing saved says that.
    var off: String? {
        switch self {
        case .sortBy: return "auto"
        case .filterCompletion: return "default"
        case .filterInLists: return "dont_filter"
        case .filterHiddenStatuses: return nil
        default: return "all"
        }
    }

    /// The list field it is; nil for one `TaskList` does not hold.
    var path: WritableKeyPath<TaskList, String?>? {
        switch self {
        case .sortBy: return \.sortBy
        case .filterCompletion: return \.filterCompletion
        case .filterAssignee: return \.filterAssignee
        case .filterDueDate: return \.filterDueDate
        case .filterPriority: return \.filterPriority
        case .filterAssignedBy: return \.filterAssignedBy
        case .filterHiddenStatuses: return \.filterHiddenStatuses
        case .filterRepeating: return \.filterRepeating
        case .filterInLists: return \.filterInLists
        default: return nil
        }
    }
}

/// The fields one save writes; nil clears one, and a field left out stays as saved.
typealias SortFilterPatch = [SortFilterField: String?]

nonisolated extension TaskList {
    subscript(field: SortFilterField) -> String? {
        get { field.path.flatMap { self[keyPath: $0] } }
        set { if let path = field.path { self[keyPath: path] = newValue } }
    }

    /// This list with `patch` written over its sort and filters.
    func applying(_ patch: SortFilterPatch) -> TaskList {
        var list = self
        for (field, value) in patch { list[field] = value }
        return list
    }

    /// Only what the Sort & Filters rules read, so a view that asks as it draws sends little.
    var sortAndFilters: TaskList {
        var view = TaskList(id: id, name: name)
        for field in SortFilterField.onAList { view[field] = self[field] }
        return view
    }
}
