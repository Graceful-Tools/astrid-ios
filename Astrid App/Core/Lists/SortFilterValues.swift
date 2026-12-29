//  SortFilterValues.swift
//  What a Sort & Filters form is set to, for a list and for a project alike (ADEV-1440): one value
//  per field the core's choices name (`ListSortFilterChoices.Field`), each with the value that
//  means "off". The iOS and Mac forms bind to it; where it is read from and saved to is the
//  caller's — a list's own fields, or the person's saved project view.

import AstridCore
import Foundation

struct SortFilterValues: Equatable {
    typealias Field = ListSortFilterChoices.Field

    private var values: [Field: String] = [:]

    /// The form for `list`: its own sort and filters, or a project's saved view in a list's shape
    /// (`ProjectViewRule.savedView`).
    init(_ list: TaskList) {
        for field in Field.allCases { values[field] = list[keyPath: Self.path(field)] }
    }

    subscript(field: Field) -> String {
        get { values[field] ?? Self.off(field) }
        set { values[field] = newValue }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        Field.allCases.allSatisfy { lhs[$0] == rhs[$0] }
    }

    /// The fields set differently in `other`.
    func changes(from other: Self) -> [Field] { Field.allCases.filter { self[$0] != other[$0] } }

    /// The value that sorts automatically, or filters nothing.
    static func off(_ field: Field) -> String {
        switch field {
        case .sortBy: return "auto"
        case .filterCompletion: return "default"
        case .filterInLists: return "dont_filter"
        case .filterAssignee, .filterDueDate, .filterPriority, .filterAssignedBy, .filterRepeating: return "all"
        }
    }

    /// Every field off; the sort too unless `keepingSort`.
    mutating func clear(keepingSort: Bool = false) {
        for field in Field.allCases where !(keepingSort && field == .sortBy) { self[field] = Self.off(field) }
    }

    /// Whether any filter is on. The sort hides nothing.
    var isFiltering: Bool { Field.allCases.contains { $0 != .sortBy && self[$0] != Self.off($0) } }

    /// `list` with these values as its own.
    func applied(to list: TaskList) -> TaskList {
        var list = list
        for field in Field.allCases { list[keyPath: Self.path(field)] = self[field] }
        return list
    }

    /// The payload that saves them on a list.
    var updates: [String: String] {
        Dictionary(uniqueKeysWithValues: Field.allCases.map { ($0.rawValue, self[$0]) })
    }

    /// The list field each one is.
    static func path(_ field: Field) -> WritableKeyPath<TaskList, String?> {
        switch field {
        case .sortBy: return \.sortBy
        case .filterCompletion: return \.filterCompletion
        case .filterAssignee: return \.filterAssignee
        case .filterDueDate: return \.filterDueDate
        case .filterPriority: return \.filterPriority
        case .filterAssignedBy: return \.filterAssignedBy
        case .filterRepeating: return \.filterRepeating
        case .filterInLists: return \.filterInLists
        }
    }
}
