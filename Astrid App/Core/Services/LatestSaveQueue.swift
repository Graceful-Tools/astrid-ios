//  LatestSaveQueue.swift
//  Astrid — one save at a time, the latest change never lost (ADEV-1037).
//
//  List Settings' Sort & Filters tab sends every filter field on each change. It used to skip a
//  save while one was in flight, so a second change made during the first save was never sent:
//  the picker showed it, the server never had it. The queue runs one save at a time and, when
//  changes arrive meanwhile, keeps only the newest and runs it once the current save finishes.
//  Each save carries the whole state, so the newest supersedes anything submitted before it.

import Foundation

@MainActor
final class LatestSaveQueue {
    typealias Save = @MainActor () async -> Void

    /// True while a save runs or one is waiting to.
    private(set) var isSaving = false
    private var pending: Save?

    func submit(_ save: @escaping Save) {
        guard !isSaving else {
            pending = save   // replaces any earlier waiting save: the newest state wins
            return
        }
        isSaving = true
        _Concurrency.Task { @MainActor in
            var next: Save? = save
            while let current = next {
                await current()
                next = pending
                pending = nil
            }
            isSaving = false
        }
    }
}
