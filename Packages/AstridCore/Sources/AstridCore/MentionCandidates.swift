import Foundation

/// Who and what the `@person` / `#list` / `!task` popup offers — astrid-core's
/// `mentionCandidates` rule (`parse::mentions::suggestions`; core ADEV-1041, `design/EXCEPTIONS.md`
/// W16 and AP3; ADEV-1046).
///
/// `@` is the task's creator and assignee, the owners, members and admins of its lists and the
/// account's agents, then the people of the projects those lists are in — never the reader. `#` is real lists, ten at most. `!` is the
/// open list's tasks first, unfinished before finished, newest edit first, fifteen at most. The
/// shell sends what its cache holds and draws the rows in the order they come back.

/// A person as the rule reads one.
public struct MentionUserInput: Encodable, Equatable, Sendable {
    public let id: String
    public let name: String?
    public let email: String?
    public let isAIAgent: Bool?

    public init(id: String, name: String?, email: String?, isAIAgent: Bool?) {
        self.id = id; self.name = name; self.email = email; self.isAIAgent = isAIAgent
    }

    private enum CodingKeys: String, CodingKey { case id, name, email, isAIAgent }
}

/// One `listMembers` row: the canonical membership.
public struct MentionMemberInput: Encodable, Equatable, Sendable {
    public let userId: String
    public let role: String
    public let user: MentionUserInput?

    public init(userId: String, role: String, user: MentionUserInput?) {
        self.userId = userId; self.role = role; self.user = user
    }
}

/// A list: a `#` row, the name a `!` row shows, and — for the lists a task is on — its people.
public struct MentionListInput: Encodable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// `PRIVATE`, `SHARED` or `PUBLIC`, as the wire spells it.
    public let privacy: String?
    public let isVirtual: Bool?
    public let listType: String?
    /// The project it is in, whose people are offered after its own (ADEV-1692).
    public let projectId: String?
    public let owner: MentionUserInput?
    public let listMembers: [MentionMemberInput]?
    public let admins: [MentionUserInput]?
    public let members: [MentionUserInput]?

    public init(id: String, name: String, privacy: String? = nil, isVirtual: Bool? = nil,
                listType: String? = nil, projectId: String? = nil, owner: MentionUserInput? = nil,
                listMembers: [MentionMemberInput]? = nil, admins: [MentionUserInput]? = nil,
                members: [MentionUserInput]? = nil) {
        self.id = id; self.name = name; self.privacy = privacy; self.isVirtual = isVirtual
        self.listType = listType; self.projectId = projectId; self.owner = owner; self.listMembers = listMembers
        self.admins = admins; self.members = members
    }
}

/// A project a list is in, with its people (ADEV-1692; core ADEV-1690).
public struct MentionProjectInput: Encodable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let owner: MentionUserInput?
    public let members: [MentionMemberInput]?

    public init(id: String, name: String, owner: MentionUserInput? = nil, members: [MentionMemberInput]? = nil) {
        self.id = id; self.name = name; self.owner = owner; self.members = members
    }
}

/// A task: the one the comment is on, or a `!` candidate.
public struct MentionTaskInput: Encodable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let completed: Bool
    public let listIds: [String]?
    public let updatedAt: Date?
    public let creator: MentionUserInput?
    public let assignee: MentionUserInput?

    public init(id: String, title: String, completed: Bool = false, listIds: [String]? = nil,
                updatedAt: Date? = nil, creator: MentionUserInput? = nil,
                assignee: MentionUserInput? = nil) {
        self.id = id; self.title = title; self.completed = completed; self.listIds = listIds
        self.updatedAt = updatedAt; self.creator = creator; self.assignee = assignee
    }
}

/// One row of the popup, in the core's order.
public struct MentionCandidate: Decodable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case mention, list, task }

    public let kind: Kind
    public let id: String
    /// What is drawn, and what goes into the reference.
    public let label: String
    /// A person's email, a list's sharing, a task's first list.
    public let secondary: String?
    public let isAgent: Bool
    public let completed: Bool

    public init(kind: Kind, id: String, label: String, secondary: String?, isAgent: Bool, completed: Bool) {
        self.kind = kind; self.id = id; self.label = label; self.secondary = secondary
        self.isAgent = isAgent; self.completed = completed
    }
}

extension CoreRules {
    /// The rows for a trigger and what was typed after it. `task` is the one the comment is on — a
    /// chat with no task sends one standing for the channel, on the channel's list. `lists`, `projects`,
    /// `tasks` and `users` are what the cache holds; `me` is the reader; `selectedListId` is the
    /// list open on screen. An empty array is no rows, not a failure.
    public static func mentionCandidates(kind: MentionCandidate.Kind, query: String,
                                         task: MentionTaskInput,
                                         lists: [MentionListInput] = [],
                                         projects: [MentionProjectInput] = [],
                                         tasks: [MentionTaskInput] = [],
                                         users: [MentionUserInput] = [],
                                         me: String? = nil,
                                         selectedListId: String? = nil) throws -> [MentionCandidate] {
        try ask(MentionCandidatesRequest(triggerKind: kind, query: query, task: task, lists: lists, projects: projects,
                                         tasks: tasks, users: users, me: me,
                                         selectedListId: selectedListId),
                as: [MentionCandidate].self)
    }
}

private struct MentionCandidatesRequest: Encodable {
    let kind = "mentionCandidates"
    let triggerKind: MentionCandidate.Kind
    let query: String
    let task: MentionTaskInput
    let lists: [MentionListInput]
    let projects: [MentionProjectInput]
    let tasks: [MentionTaskInput]
    let users: [MentionUserInput]
    let me: String?
    let selectedListId: String?

    private enum CodingKeys: String, CodingKey {
        case kind, triggerKind, query, task, lists, projects, tasks, users, me, selectedListId
    }
}
