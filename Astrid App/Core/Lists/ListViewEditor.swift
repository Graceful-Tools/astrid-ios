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

    /// The changes not saved yet.
    @Published private(set) var pending: SortFilterPatch = [:]

    private let queue = LatestSaveQueue()
    private let save: Save

    /// - Parameter save: how to save a list's fields; `ListService` by default.
    init(save: Save? = nil) {
        self.save = save ?? { try await ListService.shared.updateListAdvanced(listId: $0, updates: $1) }
    }

    /// `list` as the form shows it: the changes still being saved written over it.
    func view(of list: TaskList) -> TaskList { list.applying(pending) }

    /// Show `patch` and save it; `saved` is given the list once it is.
    func write(_ patch: SortFilterPatch, listId: String, saved: @escaping @MainActor (TaskList) -> Void = { _ in }) {
        pending.merge(patch) { _, new in new }
        queue.submit { [self] in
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
