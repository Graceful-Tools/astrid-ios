//  FilteredLineVisibility.swift
//  Whether the "Filtered" line is drawn (ADEV-1740). Hide puts it away for one list, project or My
//  Tasks on this device. Whether it stays away is astrid-core's `filteredLineHidden` (ADEV-1754); this
//  keeps what the core says to remember. A refresh shows a hidden line for a moment, as people refresh
//  when they miss something the filters may be hiding. Hiding never takes a filter off.

import AstridCore
import Combine
import Foundation
import SwiftUI

@MainActor
final class FilteredLineVisibility: ObservableObject {
    static let shared = FilteredLineVisibility()

    /// One view that has the line, and the filters it has on.
    struct Place {
        let key: String
        let view: TaskList
        /// False until the filters are read: none yet would look like all of them taken off.
        var isLoaded = true

        static func list(_ list: TaskList) -> Place { Place(key: "list:\(list.id)", view: list) }
        static func project(_ projectId: String, view: TaskList, isLoaded: Bool) -> Place {
            Place(key: "project:\(projectId)", view: view, isLoaded: isLoaded)
        }
        static func myTasks(_ preferences: MyTasksPreferences) -> Place {
            Place(key: "myTasks", view: FilteredLineRule.view(of: preferences))
        }
    }

    /// Long enough to read the line and tap Clear.
    nonisolated static let peekDuration: Duration = .seconds(8)
    private static let storageKey = "filteredLine.hidden"

    /// What the core said to remember of each hidden line. Not published, because `shows` prunes it as
    /// views draw, which changes no answer; `hide` says so itself.
    private var hidden: [String: [String]]
    @Published private(set) var isPeeking = false

    private let defaults: UserDefaults
    private let peekDuration: Duration
    private var peekEnd: _Concurrency.Task<Void, Never>?

    init(defaults: UserDefaults = .standard, peekDuration: Duration = FilteredLineVisibility.peekDuration) {
        self.defaults = defaults
        self.peekDuration = peekDuration
        hidden = defaults.dictionary(forKey: Self.storageKey) as? [String: [String]] ?? [:]
    }

    /// Ask it whenever the place is drawn, line or no line: it forgets the filters taken off since.
    func shows(_ place: Place) -> Bool {
        guard let kept = hidden[place.key], place.isLoaded,
              let answer = FilteredLineRule.hidden(place.view, remembered: kept) else { return true }
        if answer.remember != kept { keep(answer.remember, for: place) }
        return isPeeking || !answer.hidden
    }

    /// Hide was tapped; `line` is the one it was on.
    func hide(_ place: Place, line: FilteredLine) {
        peekEnd?.cancel()
        withAnimation(ReducedMotion.standardSpring()) {
            objectWillChange.send()
            isPeeking = false
            keep(line.hide.remember, for: place)
        }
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

    private func keep(_ remember: [String], for place: Place) {
        hidden[place.key] = remember.isEmpty ? nil : remember
        defaults.set(hidden, forKey: Self.storageKey)
    }
}
