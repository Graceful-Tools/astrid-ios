//  BlockerSearch.swift
//  Finding a task to wait on (ADEV-1449): the one search behind the move-to-Waiting prompt, the
//  iOS picker in task details and the Mac's. Each draws the results its own way; what is asked,
//  when, and what is left out is decided here.

import Combine
import SwiftUI

extension View {
    /// For the field a `BlockerSearch` is typed in. The keyboard must leave the words alone: it
    /// turned the letters of an id into a dictionary word as the "-" was typed, and the search then
    /// found nothing (ADEV-1449).
    func blockerSearchField() -> some View {
        #if os(iOS)
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }
}

@MainActor
final class BlockerSearch: ObservableObject {
    /// What is typed. A view runs `search()` from `.task(id: query)`, which cancels the last one.
    @Published var query = ""
    @Published private var found: [BlockerSearchHit] = []
    @Published private var excludedIds: Set<String>
    /// The query `found` answers, so "no matching tasks" is said only of a search that has run.
    @Published private var answeredQuery: String?

    private let task: Task
    private let service: TaskBlockerService
    private let debounce: Duration

    init(task: Task, excludedIds: [String] = [], service: TaskBlockerService? = nil,
         debounce: Duration = .milliseconds(200)) {
        self.task = task
        self.excludedIds = Set(excludedIds)
        self.service = service ?? .shared
        self.debounce = debounce
    }

    /// The tasks to offer.
    var hits: [BlockerSearchHit] { found.filter { !excludedIds.contains($0.id) } }

    var hasNoResults: Bool {
        TaskBlockers.shouldSearch(query) && answeredQuery == query && hits.isEmpty
    }

    func search() async {
        let asked = query
        try? await _Concurrency.Task.sleep(for: debounce)
        guard !_Concurrency.Task.isCancelled else { return }
        var answer: [BlockerSearchHit] = []
        do {
            answer = try await service.candidates(query: asked, task: task, excludedIds: [])
        } catch {
            AppLog.debug("❌ [BlockerSearch] search failed: \(error)")
        }
        guard !_Concurrency.Task.isCancelled else { return }
        found = answer
        answeredQuery = asked
    }

    /// Leave out what is already linked to the task, for a surface that has not loaded it. A task
    /// still being typed is linked to nothing.
    func excludeLinkedTasks() async {
        guard task.id != WaitCondition.draftTaskId,
              let linked = try? await service.blockers(taskId: task.id) else { return }
        excludedIds.formUnion(TaskBlockers.excludedIds(blockedBy: linked.blockedBy, dependentIds: linked.dependentIds))
    }

    /// A hit just added is offered no more, or again if the add failed.
    func setAdded(_ isAdded: Bool, _ hit: BlockerSearchHit) {
        if isAdded { excludedIds.insert(hit.id) } else { excludedIds.remove(hit.id) }
    }
}
