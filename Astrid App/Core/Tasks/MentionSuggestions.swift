//  MentionSuggestions.swift
//  Who and what the @ / # / ! popup offers, as astrid-core decides it (ADEV-1046; core ADEV-1041,
//  design/EXCEPTIONS.md AP3).
//
//  The iOS comment box, the iOS shared composers and the Mac composers each built this list in
//  Swift — three orders, three limits (the Mac offered six of each, members only, and dropped
//  completed tasks). The core's `mentionCandidates` rule is the one answer now: people are the
//  agents, the task's creator and assignee, then each of its lists' people, never the reader;
//  lists are real ones, ten at most; tasks are the open list's first, unfinished before finished,
//  newest edit first, fifteen at most. This file only translates the app's models in. What a row
//  looks like (icon, avatar, badge) stays with each surface.

import AstridCore
import Foundation

enum MentionSuggestions {
    /// The rows for a trigger and what was typed after it, in the core's order.
    ///
    /// - task: the task the comment is on. With none (a list chat, quick add) the box stands for
    ///   `listId`'s list, or for every cached list when there is no real list either.
    /// - listId: the list open on screen; its tasks come first for `!`.
    /// - members: a `/members` fetch for the box's list, which can be fresher than the cached
    ///   list's `listMembers`.
    /// - agents: the account's agents.
    static func rows(kind: MentionCandidate.Kind, query: String, task: Task?, listId: String?,
                     members: [ListMember] = [], tasks: [Task], lists: [TaskList],
                     agents: [User], me: String?) -> [MentionCandidate] {
        let openList = realListId(listId, in: lists)
        var onLists: [String]
        if let task {
            onLists = task.listIds ?? task.lists?.map(\.id) ?? []
        } else if let openList {
            onLists = [openList]
        } else {
            onLists = lists.map(\.id)
        }
        let fetchedFor = openList ?? onLists.first
        var listInputs: [MentionListInput]
        switch kind {
        case .mention:
            // Only the lists the box is on carry people.
            listInputs = lists.filter { onLists.contains($0.id) }.map {
                peopleInput($0, extra: $0.id == fetchedFor ? members : [])
            }
            // A member fetch for a list the cache does not hold still counts.
            if !members.isEmpty, !listInputs.contains(where: { $0.id == fetchedFor }) {
                let id = fetchedFor ?? ""
                listInputs.append(MentionListInput(id: id, name: "", listMembers: members.map(memberInput)))
                if !onLists.contains(id) { onLists.append(id) }
            }
        case .list, .task:
            listInputs = lists.map(placeInput)
        }
        let context = task.map { taskInput($0, listIds: onLists) }
            ?? MentionTaskInput(id: "", title: "", listIds: onLists)
        return (try? CoreRules.mentionCandidates(
            kind: kind, query: query, task: context, lists: listInputs,
            tasks: kind == .task ? tasks.map { taskInput($0, listIds: $0.listIds ?? $0.lists?.map(\.id)) } : [],
            users: agents.map(userInput), me: me, selectedListId: openList)) ?? []
    }

    /// `my-tasks` and saved filters are views, not lists a task can be on.
    private static func realListId(_ id: String?, in lists: [TaskList]) -> String? {
        guard let id, let list = lists.first(where: { $0.id == id }), list.isVirtual != true else { return nil }
        return id
    }

    private static func userInput(_ user: User) -> MentionUserInput {
        MentionUserInput(id: user.id, name: user.name, email: user.email, isAIAgent: user.isAIAgent)
    }

    private static func placeInput(_ list: TaskList) -> MentionListInput {
        MentionListInput(id: list.id, name: list.name, privacy: list.privacy?.rawValue,
                         isVirtual: list.isVirtual, listType: list.listType)
    }

    /// A list with its people. `listMembers` is the canonical membership (ASTRID.md §8 row 3); the
    /// legacy `admins` / `members` arrays are not populated by the endpoints iOS calls and are not
    /// sent (AITD-316).
    private static func peopleInput(_ list: TaskList, extra: [ListMember]) -> MentionListInput {
        let rows = (list.listMembers ?? []) + extra
        return MentionListInput(
            id: list.id, name: list.name, privacy: list.privacy?.rawValue,
            isVirtual: list.isVirtual, listType: list.listType, owner: list.owner.map(userInput),
            listMembers: rows.map(memberInput))
    }

    private static func memberInput(_ member: ListMember) -> MentionMemberInput {
        MentionMemberInput(userId: member.userId, role: member.role, user: member.user.map(userInput))
    }

    /// A task never edited counts from when it was made, as the Swift sort did.
    private static func taskInput(_ task: Task, listIds: [String]?) -> MentionTaskInput {
        MentionTaskInput(id: task.id, title: task.title, completed: task.completed, listIds: listIds,
                         updatedAt: task.updatedAt ?? task.createdAt,
                         creator: task.creator.map(userInput), assignee: task.assignee.map(userInput))
    }
}
