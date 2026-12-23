//  AssignableAgents.swift
//  Astrid — the agents every assignee picker offers, on iOS and the Mac alike (ADEV-1123).
//
//  Quick add's sheet and the Mac's pickers read `AIAgentCache` and never asked the server, and chat
//  wrote its own, different list into that cache. So the agents on offer depended on which screens
//  had been open: none on an iPhone, chat's whole list on an iPad.
//
//  This is the one loader. The answer is the account's (`/users/search`, the web's picker
//  request), it says which agents are connected, and it has a cache of its own for offline that
//  nothing else writes to. A picker observes `shared` and calls `refresh()` when it appears.

import Combine
import Foundation

@MainActor
final class AssignableAgents: ObservableObject {
    static let shared = AssignableAgents()

    /// The last answer, or the cached one until the server has given one. Whole records: an agent
    /// that gets connected is a new value, even though its id is not.
    @Published private(set) var agents: [User]

    private let cache: AIAgentCache
    private let search: () async throws -> [User]
    /// The request that is out. Pickers that appear together share it.
    private var loading: _Concurrency.Task<Void, Never>?
    /// Moves on at sign-out, so an answer to the previous account is dropped.
    private var account = 0

    /// `cache` and `search` are the app's own; a test passes its own.
    init(cache: AIAgentCache = .assignable,
         search: @escaping () async throws -> [User] = {
             try await RemoteResourceService.shared.searchUsersWithAIAgents(query: "", taskId: nil, listIds: nil)
         }) {
        self.cache = cache
        self.search = search
        agents = cache.load() ?? []
    }

    /// Ask the server. On failure the last answer stays.
    func refresh() async {
        if let loading { return await loading.value }
        let asked = account
        let request = _Concurrency.Task { await load(for: asked) }
        loading = request
        await request.value
        if asked == account { loading = nil }
    }

    private func load(for asked: Int) async {
        do {
            let answer = try await search().filter { $0.isAIAgent == true }
            guard asked == account else { return }
            if answer.isEmpty { cache.clear() } else { cache.save(answer) }
            guard answer != agents else { return }
            agents = answer
            answer.forEach(UserImageCache.shared.cacheUser)
        } catch {
            AppLog.debug("❌ [AssignableAgents] Failed to load agents: \((error as NSError).localizedDescription)")
        }
    }

    /// Forget everything, at sign-out.
    func reset() {
        account += 1
        loading = nil
        cache.clear()
        agents = []
    }
}
