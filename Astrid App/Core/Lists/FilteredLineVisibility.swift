//  FilteredLineVisibility.swift
//  Whether the "Filtered" line is drawn (ADEV-1740). Hide puts it away for one list, project or My
//  Tasks on this device, for the filters it was showing: a filter added or changed since, by anybody,
//  brings it back. A refresh shows a hidden line for a moment, as people refresh when they miss
//  something the filters may be hiding. Hiding never takes a filter off.

import Combine
import Foundation
import SwiftUI

@MainActor
final class FilteredLineVisibility: ObservableObject {
    static let shared = FilteredLineVisibility()

    /// One view that has the line, and the filters it has on.
    struct Place: Equatable {
        let key: String
        let filters: Set<String>

        static func list(_ list: TaskList) -> Place { Place(key: "list:\(list.id)", filters: list.filtersOn) }
        static func project(_ projectId: String, view: TaskList) -> Place {
            Place(key: "project:\(projectId)", filters: view.filtersOn)
        }
        static func myTasks(_ preferences: MyTasksPreferences) -> Place {
            var filters = preferences.asList.filtersOn
            // `asList` holds the first priority only.
            for priority in preferences.filterPriority ?? [] { filters.insert("filterPriority=\(priority)") }
            return Place(key: "myTasks", filters: filters)
        }
    }

    /// Long enough to read the line and tap Clear.
    nonisolated static let peekDuration: Duration = .seconds(8)
    private static let storageKey = "filteredLine.hidden"

    /// The filters each hidden line was showing.
    @Published private var hidden: [String: [String]]
    @Published private(set) var isPeeking = false

    private let defaults: UserDefaults
    private let peekDuration: Duration
    private var peekEnd: _Concurrency.Task<Void, Never>?

    init(defaults: UserDefaults = .standard, peekDuration: Duration = FilteredLineVisibility.peekDuration) {
        self.defaults = defaults
        self.peekDuration = peekDuration
        hidden = defaults.dictionary(forKey: Self.storageKey) as? [String: [String]] ?? [:]
    }

    func shows(_ place: Place) -> Bool {
        isPeeking || !isHidden(place)
    }

    func hide(_ place: Place) {
        peekEnd?.cancel()
        withAnimation(ReducedMotion.standardSpring()) {
            isPeeking = false
            hidden[place.key] = place.filters.sorted()
        }
        defaults.set(hidden, forKey: Self.storageKey)
    }

    /// A refresh ended: every hidden line shows for a moment.
    func peek() {
        guard !hidden.isEmpty else { return }
        peekEnd?.cancel()
        withAnimation(ReducedMotion.standardSpring()) { isPeeking = true }
        peekEnd = _Concurrency.Task { [weak self, peekDuration] in
            try? await _Concurrency.Task.sleep(for: peekDuration)
            guard !_Concurrency.Task.isCancelled else { return }
            withAnimation(ReducedMotion.standardSpring()) { self?.isPeeking = false }
        }
    }

    /// Fewer filters than were hidden is nothing new to say.
    private func isHidden(_ place: Place) -> Bool {
        hidden[place.key].map { place.filters.isSubset(of: $0) } ?? false
    }
}

private extension TaskList {
    /// Each filter that is on, as "field=value".
    var filtersOn: Set<String> {
        var on = Set(otherFilters.map { "\($0.key)=\($0.value)" })
        for field in SortFilterField.onAList where field != .sortBy {
            if let value = self[field], !value.isEmpty, value != field.off { on.insert("\(field.rawValue)=\(value)") }
        }
        return on
    }
}
