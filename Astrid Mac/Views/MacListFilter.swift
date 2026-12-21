//  MacListFilter.swift
//  Astrid for Mac — pure option model for the list filter editor (Task a2bf6ccb).
//
//  The option VALUES are the exact strings the SHARED reader (astrid-core's `rowsForList`, since
//  AITD-460) understands, so editing them on Mac produces the same filtered set
//  as iOS/web. Pure + testable; the sheet is just presentation over this.

#if os(macOS)
import AstridCore
import Foundation

enum MacListFilter {
    struct Option: Identifiable, Equatable {
        let value: String
        let label: String
        var id: String { value }
        init(_ value: String, _ label: String) { self.value = value; self.label = label }
    }

    // Every option below is astrid-core's `listFilterOptions` answer, the one iOS's
    // ListSortFiltersTab draws (ADEV-1048, core ADEV-1053): same values (the cross-platform
    // contract), same order, same keys, so both apps read identically in every language. Mac once
    // invented its own wording ("Show", "Active only", "Any priority") and then kept a copy of iOS's
    // table; neither app keeps a table now.
    private static func options(_ field: ListSortFilterChoices.Field, policyStated: Bool = false) -> [Option] {
        ListSortFilterChoices.choices(field, for: ListFilterSettings(id: ""), policyStated: policyStated)
            .map { Option($0.value, $0.label) }
    }

    /// Completion — the values the core's completion filter reads ("default"/"all"/"completed"/"incomplete").
    static var completion: [Option] { options(.filterCompletion) }
    /// Priority — iOS labels: 3 = Highest, 2 = High, 1 = Medium, 0 = Low.
    static var priority: [Option] { options(.filterPriority) }
    static var dueDate: [Option] { options(.filterDueDate) }
    static var assignee: [Option] { options(.filterAssignee) }
    /// Sort — "when" is Due Date; Recently completed included.
    static var sort: [Option] { options(.sortBy) }
    /// The sort choices, with Policy last only where a trade-off policy is stated (ADEV-321, web ADEV-281).
    static func sort(policyStated: Bool) -> [Option] { options(.sortBy, policyStated: policyStated) }
    static var assignedBy: [Option] { options(.filterAssignedBy) }
    /// Repeating — the specific cadences, not just a yes/no.
    static var repeating: [Option] { options(.filterRepeating) }

    /// Default (inactive) sentinel for each dimension.
    static func isDefault(_ value: String?, dimension: Dimension) -> Bool {
        let v = value ?? dimension.defaultValue
        return v.isEmpty || v == dimension.defaultValue
    }

    enum Dimension { case completion, priority, dueDate, assignee, repeating
        // Only completion has ever had a non-"all" default; the rest, repeating included, are "all".
        var defaultValue: String { self == .completion ? "default" : "all" }
    }

    /// How many dimensions are set to a non-default value (drives the toolbar's active badge).
    static func activeCount(completion: String?, priority: String?, dueDate: String?, assignee: String?,
                            repeating: String? = nil, assignedBy: String? = nil) -> Int {
        var n = 0
        if !isDefault(completion, dimension: .completion) { n += 1 }
        if !isDefault(priority, dimension: .priority) { n += 1 }
        if !isDefault(dueDate, dimension: .dueDate) { n += 1 }
        if !isDefault(assignee, dimension: .assignee) { n += 1 }
        // Repeating and assigned-by are two of the six controls the sheet offers, and they were
        // missing here (task 70d849f8): a repeating-only filter counted as zero, which left the
        // "Save as Smart List" link disabled, the toolbar badge unlit and Clear greyed out. They
        // default to nil so callers that predate them keep their old answer.
        if !isDefault(repeating, dimension: .repeating) { n += 1 }
        if !isDefault(assignedBy, dimension: .assignee) { n += 1 }
        return n
    }

    /// The `updateListAdvanced` payload that turns a freshly-created list into a saved-filter (Smart)
    /// list carrying the current filters — mirrors iOS SaveFilterDialog (Task efd05e56).
    static func smartListUpdates(completion: String, priority: String, dueDate: String,
                                 assignee: String, sortBy: String,
                                 repeating: String = "all", assignedBy: String = "all") -> [String: Any] {
        [
            "isVirtual": true,
            "sortBy": sortBy,
            "filterCompletion": completion,
            "filterPriority": priority,
            "filterDueDate": dueDate,
            "filterAssignee": assignee,
            // Both were dropped before (task 70d849f8), so a Smart List saved from a repeating or
            // assigned-by filter silently showed different tasks than the filter it was saved from.
            "filterRepeating": repeating,
            "filterAssignedBy": assignedBy,
        ]
    }

    /// Turn a saved-filter list back into a normal one (task 0e09b224).
    ///
    /// Deliberately ONLY the flag. The filters stay on the list — they simply stop deciding
    /// membership — because clearing them here would destroy a setup the user may have spent
    /// real time on, for a toggle they might flip straight back.
    static func revertToNormalListUpdates() -> [String: Any] {
        ["isVirtual": false]
    }
}
#endif
