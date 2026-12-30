//  MacListFilter.swift
//  Astrid for Mac — pure option model for the list filter editor (Task a2bf6ccb).
//
//  The option VALUES are the exact strings the SHARED reader (astrid-core's `rowsForList`, since
//  AITD-460) understands, so editing them on Mac produces the same filtered set
//  as iOS/web. Pure + testable; the sheet is just presentation over this.

#if os(macOS)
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
    private static func options(_ field: SortFilterField, policyStated: Bool = false) -> [Option] {
        ListSortFilterChoices.choices(field, for: TaskList(id: "", name: ""), policyStated: policyStated)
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
