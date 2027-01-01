//  ListViewEditor.swift
//  A list's sort and filters while a Sort & Filters form edits them, on iOS and Mac (ADEV-1451).
//  A project's are kept the same way by `ProjectBoardRowsService`.
//
//  A change shows at once, over the list as it is cached, and only the fields that changed are
//  sent. One save runs at a time (ADEV-1037), and it sends every change made since the last.

import Combine
import Foundation

@MainActor
final class ListViewEditor: ObservableObject {
    typealias Save = @MainActor (_ listId: String, _ updates: [String: Any]) async throws -> TaskList
    typealias Clear = @MainActor (_ listId: String) async throws -> TaskList?

    /// The changes not saved yet.
    @Published private(set) var pending: SortFilterPatch = [:]
    /// Clear was tapped and has not run yet.
    private var clears = false

    private let queue = LatestSaveQueue()
    private let save: Save
    private let clear: Clear

    /// - Parameters:
    ///   - save: how to save a list's fields; `ListService` by default.
    ///   - clear: how to take its filters off; `ListService` by default.
    init(save: Save? = nil, clear: Clear? = nil) {
        self.save = save ?? { try await ListService.shared.updateListAdvanced(listId: $0, updates: $1) }
        self.clear = clear ?? { try await ListService.shared.clearFilters(listId: $0) }
    }

    /// `list` as the form shows it: the changes still being saved written over it.
    func view(of list: TaskList) -> TaskList { list.applying(pending) }

    /// Show `patch` and save it; `saved` is given the list once it is.
    func write(_ patch: SortFilterPatch, listId: String, saved: @escaping @MainActor (TaskList) -> Void = { _ in }) {
        pending.merge(patch) { _, new in new }
        send(listId, saved)
    }

    /// Take the filters off, as the "Filtered" line's Clear does (ADEV-1708): the core decides what
    /// they go back to, and the sort stays. A filter still being saved is dropped.
    func clearFilters(listId: String, saved: @escaping @MainActor (TaskList) -> Void = { _ in }) {
        pending = pending.filter { $0.key == .sortBy }
        clears = true
        send(listId, saved)
    }

    private func send(_ listId: String, _ saved: @escaping @MainActor (TaskList) -> Void) {
        queue.submit { [self] in
            if clears {
                clears = false
                do {
                    if let cleared = try await clear(listId) { saved(cleared) }
                } catch {
                    AppLog.debug("❌ [ListViewEditor] filters not cleared: \(error)")
                }
            }
            let sending = pending
            guard !sending.isEmpty else { return }
            let result: TaskList?
            do {
                result = try await save(listId, Self.updates(sending))
            } catch {
                AppLog.debug("❌ [ListViewEditor] sort and filters not saved: \(error)")
                result = nil
            }
            // A field changed again meanwhile is still to be saved.
            for (field, value) in sending where pending[field] == .some(value) { pending.removeValue(forKey: field) }
            if let result { saved(result) }
        }
    }

    /// The list fields `patch` writes. A cleared one is sent as null: left out, the server would
    /// keep the old value.
    static func updates(_ patch: SortFilterPatch) -> [String: Any] {
        var updates: [String: Any] = [:]
        for (field, value) in patch { updates[field.rawValue] = value ?? NSNull() }
        return updates
    }
}
