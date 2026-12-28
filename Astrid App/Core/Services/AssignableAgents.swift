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
    /// The agents on some lists, as the server last answered for those lists. Whether you may give
    /// a personal agent work is its owner's choice per list (ADEV-1382), so the account's answer
    /// cannot say it.
    @Published private var onLists: [Set<String>: [User]] = [:]

    private let cache: AIAgentCache
    private let search: () async throws -> [User]
    private let searchLists: ([String]) async throws -> [User]
    /// The request that is out. Pickers that appear together share it.
    private var loading: _Concurrency.Task<Void, Never>?
    /// Moves on at sign-out, so an answer to the previous account is dropped.
    private var account = 0

    /// `cache` and the searches are the app's own; a test passes its own.
    init(cache: AIAgentCache = .assignable,
         searchLists: @escaping ([String]) async throws -> [User] = {
             try await RemoteResourceService.shared.searchUsersWithAIAgents(query: "", taskId: nil, listIds: $0)
         },
         search: @escaping () async throws -> [User] = {
             try await RemoteResourceService.shared.searchUsersWithAIAgents(query: "", taskId: nil, listIds: nil)
         }) {
        self.cache = cache
        self.search = search
        self.searchLists = searchLists
        agents = cache.load() ?? []
    }

    /// The agents a picker for a task on `listIds` asks the core about: those lists' own records
    /// first, because the core keeps the first word on whose an agent is, then the account's.
    func offered(on listIds: [String]) -> [User] {
        let here = onLists[Set(listIds)] ?? []
        let ids = Set(here.map(\.id))
        return here + agents.filter { !ids.contains($0.id) }
    }

    /// Ask the server about the agents on `listIds`. On failure the last answer stays.
    func refresh(on listIds: [String]) async {
        guard !listIds.isEmpty else { return }
        let asked = account
        do {
            let answer = try await searchLists(listIds)
            guard asked == account else { return }
            note(answer, on: listIds)
        } catch {
            AppLog.debug("❌ [AssignableAgents] Failed to load a list's agents: \((error as NSError).localizedDescription)")
        }
    }

    /// Keep the agents in a search a picker made itself.
    func note(_ users: [User], on listIds: [String]) {
        let answer = users.filter { $0.isAIAgent == true }
        guard !listIds.isEmpty, onLists[Set(listIds)] != answer else { return }
        onLists[Set(listIds)] = answer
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
        onLists = [:]
    }
}
