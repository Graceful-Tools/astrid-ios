import Foundation

/// A Sort & Filters sheet, a list's or a project's — astrid-core's `listFilterOptions` and
/// `projectViewFilterOptions` rules (core ADEV-1053 and ADEV-1448, CONTRACTS D81): every sort and
/// filter in iOS's order, under iOS's keys, with the saved choice ticked. Recently completed is a
/// sort, and Policy is offered last only when a trade-off policy is stated or it is already the
/// saved sort.
///
/// Both rules are synchronous and pure, so a sheet can ask from a view body as it draws.

/// What either rule answers.
public struct ListFilterOptions: Decodable, Equatable, Sendable {
    /// Whether any filter narrows the view.
    public let isFiltered: Bool
    public let groups: [FilterGroup]
}

/// One filter, or the sort: the field it writes and its choices.
public struct FilterGroup: Decodable, Equatable, Sendable {
    /// The field the group writes, as the API spells it (`sortBy`, `filterPriority`…).
    public let field: String
    public let titleKey: String
    public let kind: FilterKind
    /// A `single` group's choices; empty for any other kind.
    public let picks: [FilterPick]
    /// A `multi` group's choices, and only one of those has them.
    public let multi: FilterToggles?
}

/// How a group is chosen.
public enum FilterKind: String, Decodable, Sendable {
    /// One of `picks`.
    case single
    /// Any number of `multi.toggles`, each on or off.
    case multi
    /// A kind this build does not know, from a newer core. The group is left out.
    case unknown

    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// One choice in a `single` group.
public struct FilterPick: Decodable, Equatable, Sendable {
    public let field: String
    /// The value to write, exactly as the core's filters match it.
    public let value: String
    public let titleKey: String
    /// The argument `titleKey` interpolates, when it has one: a list's name for "Also in {list}".
    public let title: String?
    public let isSelected: Bool
}

/// A `multi` group's switches, its closed control's words and its way back to everything.
public struct FilterToggles: Decodable, Equatable, Sendable {
    public let toggles: [FilterToggle]
    public let summary: FilterSummary
    /// Offered only while something is hidden.
    public let showAll: FilterShowAll?
}

public struct FilterToggle: Decodable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let isShown: Bool
    /// What a tap writes to the group's field: the whole new value, nil to show everything.
    public let value: String?
}

/// What the closed control says: `title` as it is, or else `titleKey` with `shown` and `total`.
public struct FilterSummary: Decodable, Equatable, Sendable {
    public let titleKey: String?
    public let title: String?
    public let shown: Int
    public let total: Int
}

/// The row that clears a `multi` group, and what it writes.
public struct FilterShowAll: Decodable, Equatable, Sendable {
    public let titleKey: String
    public let value: String?
}
