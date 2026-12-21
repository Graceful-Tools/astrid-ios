import Foundation

/// A list's Sort & Filters sheet — astrid-core's `listFilterOptions` rule (core ADEV-1053,
/// CONTRACTS D81): every sort and filter choice in iOS's order, under iOS's keys, with the saved
/// one ticked. Recently completed is a sort, and Policy is offered last only when a trade-off
/// policy is stated or it is already the saved sort.
///
/// Synchronous and pure, so a sheet can ask from a view body as it draws.

/// One choice in a group.
public struct FilterPick: Decodable, Equatable, Sendable {
    /// The list field the choice writes, as the API spells it (`sortBy`, `filterPriority`…).
    public let field: String
    /// The value to write, exactly as the core's filters match it.
    public let value: String
    public let titleKey: String
    /// The argument `titleKey` interpolates, when it has one: a list's name for "Also in {list}".
    public let title: String?
    public let isSelected: Bool

    public init(field: String, value: String, titleKey: String, title: String? = nil, isSelected: Bool) {
        self.field = field
        self.value = value
        self.titleKey = titleKey
        self.title = title
        self.isSelected = isSelected
    }
}

/// One filter, or the sort: the field it writes and its choices.
public struct FilterGroup: Decodable, Equatable, Sendable {
    public let field: String
    public let titleKey: String
    public let picks: [FilterPick]
}

/// What the `listFilterOptions` rule answers.
public struct ListFilterOptions: Decodable, Equatable, Sendable {
    public let isFiltered: Bool
    public let groups: [FilterGroup]

    /// The group that writes `field`, if the core offers one.
    public func group(_ field: String) -> FilterGroup? {
        groups.first { $0.field == field }
    }
}

/// The list fields the sheet reads, in the API's wire shape. Absent is unset.
public struct ListFilterSettings: Encodable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var sortBy: String?
    public var filterCompletion: String?
    public var filterPriority: String?
    public var filterDueDate: String?
    public var filterAssignee: String?
    public var filterAssignedBy: String?
    public var filterRepeating: String?
    public var filterInLists: String?

    public init(
        id: String, name: String = "", sortBy: String? = nil, filterCompletion: String? = nil,
        filterPriority: String? = nil, filterDueDate: String? = nil, filterAssignee: String? = nil,
        filterAssignedBy: String? = nil, filterRepeating: String? = nil, filterInLists: String? = nil
    ) {
        self.id = id
        self.name = name
        self.sortBy = sortBy
        self.filterCompletion = filterCompletion
        self.filterPriority = filterPriority
        self.filterDueDate = filterDueDate
        self.filterAssignee = filterAssignee
        self.filterAssignedBy = filterAssignedBy
        self.filterRepeating = filterRepeating
        self.filterInLists = filterInLists
    }
}

extension CoreRules {
    /// The Sort & Filters sheet for `list`, offering the Policy sort when `policyStated`. "Also in"
    /// picks are left to the shell, which names its lists itself.
    public static func listFilterOptions(_ list: ListFilterSettings, policyStated: Bool = false) throws -> ListFilterOptions {
        try ask(ListFilterOptionsRequest(list: list, policyStated: policyStated), as: ListFilterOptions.self)
    }
}

private struct ListFilterOptionsRequest: Encodable {
    let kind = "listFilterOptions"
    let list: ListFilterSettings
    let policyStated: Bool
}
