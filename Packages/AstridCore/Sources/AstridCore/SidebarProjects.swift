import Foundation

/// The sidebar, asked of astrid-core's `sidebar` rule. The Projects section first (core `886817e`,
/// AWTD-1681, D70; ADEV-16), then every section (core ADEV-1042, D80; ADEV-1047): the order top to
/// bottom, Favorites in the arranged order, Lists A–Z without the public lists the reader does not
/// manage, the two public sections capped at 2 with their "See all", and My Tasks' badge. Which
/// rows, in what order, is the core's answer, not a Swift sort and `prefix(2)`.

/// One list as the rule reads it: whether it is a place, which project holds it, whether it is a
/// favourite, and the fields that decide whether the reader manages it (owner, admin seat).
public struct SidebarListInput: Encodable, Equatable, Sendable {
    public struct Ref: Encodable, Equatable, Sendable {
        public let id: String
        public init(id: String) { self.id = id }
    }

    public let id: String
    public let name: String
    public let projectId: String?
    public let listType: String?
    public let isFavorite: Bool?
    public let favoriteOrder: Int?
    public let isVirtual: Bool?
    public let privacy: String?
    public let publicListType: String?
    public let ownerId: String?
    public let owner: Ref?
    public let listMembers: [SidebarListMemberInput]?

    public init(id: String, name: String, projectId: String?, listType: String?,
                isFavorite: Bool? = nil, favoriteOrder: Int? = nil, isVirtual: Bool? = nil,
                privacy: String? = nil, publicListType: String? = nil, ownerId: String? = nil,
                owner: Ref? = nil, listMembers: [SidebarListMemberInput]? = nil) {
        self.id = id
        self.name = name
        self.projectId = projectId
        self.listType = listType
        self.isFavorite = isFavorite
        self.favoriteOrder = favoriteOrder
        self.isVirtual = isVirtual
        self.privacy = privacy
        self.publicListType = publicListType
        self.ownerId = ownerId
        self.owner = owner
        self.listMembers = listMembers
    }
}

/// A seat on a list, in its wire shape: presence is membership, the role refines it.
public struct SidebarListMemberInput: Encodable, Equatable, Sendable {
    public let userId: String
    public let role: String
    public let user: SidebarListInput.Ref?

    public init(userId: String, role: String, user: SidebarListInput.Ref? = nil) {
        self.userId = userId
        self.role = role
        self.user = user
    }
}

/// One project the reader can see. `key` names a project whose name is empty.
public struct SidebarProjectInput: Encodable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let key: String?
    public let color: String?

    public init(id: String, name: String, key: String?, color: String?) {
        self.id = id
        self.name = name
        self.key = key
        self.color = color
    }
}

/// One row of the Projects section: the project, and the ids of its lists in drawing order.
public struct SidebarProjectRow: Decodable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let color: String
    public let listIds: [String]

    public init(id: String, name: String, color: String, listIds: [String]) {
        self.id = id
        self.name = name
        self.color = color
        self.listIds = listIds
    }

    private enum CodingKeys: String, CodingKey { case id, name, color, lists }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        color = try container.decodeIfPresent(String.self, forKey: .color) ?? ""
        listIds = try container.decodeIfPresent([SidebarListId].self, forKey: .lists)?.map(\.id) ?? []
    }
}

/// One public section: at most two rows (the core's `PUBLIC_SECTION_CAP`), how many the reader
/// could see in all, and whether a "See all" follows.
public struct SidebarPublicSection: Decodable, Equatable, Sendable {
    public let listIds: [String]
    public let total: Int
    public let seeAll: Bool

    private enum CodingKeys: String, CodingKey { case lists, total, seeAll }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        listIds = try container.decode([SidebarListId].self, forKey: .lists).map(\.id)
        total = try container.decode(Int.self, forKey: .total)
        seeAll = try container.decode(Bool.self, forKey: .seeAll)
    }
}

/// The whole sidebar as the core answers it. `order` names the sections top to bottom by the
/// field holding each; a section with nothing to draw is skipped by the shell.
public struct SidebarSections: Decodable, Equatable, Sendable {
    public let order: [String]
    /// My Tasks' number, as the caller counted it and the core placed it; nil when none was given.
    public let myTasksBadge: Int?
    public let favoriteIds: [String]
    public let listIds: [String]
    public let projects: [SidebarProjectRow]?
    public let publicSharedLists: SidebarPublicSection?
    public let publicLists: SidebarPublicSection?

    private enum CodingKeys: String, CodingKey {
        case order, myTasks, favorites, lists, projects, publicSharedLists, publicLists
    }
    private struct Counted: Decodable { let taskCount: Int? }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        order = try container.decode([String].self, forKey: .order)
        myTasksBadge = try container.decodeIfPresent(Counted.self, forKey: .myTasks)?.taskCount
        favoriteIds = try container.decode([SidebarListId].self, forKey: .favorites).map(\.id)
        listIds = try container.decode([SidebarListId].self, forKey: .lists).map(\.id)
        projects = try container.decodeIfPresent([SidebarProjectRow].self, forKey: .projects)
        publicSharedLists = try container.decodeIfPresent(SidebarPublicSection.self, forKey: .publicSharedLists)
        publicLists = try container.decodeIfPresent(SidebarPublicSection.self, forKey: .publicLists)
    }
}

private struct SidebarListId: Decodable { let id: String }

extension CoreRules {
    /// The Projects section, or nil when none is drawn: Project Mode is off (`projects` nil), the
    /// reader sees no projects, or the core could not answer.
    public static func sidebarProjects(lists: [SidebarListInput],
                                       projects: [SidebarProjectInput]?) -> [SidebarProjectRow]? {
        sidebarSections(lists: lists, projects: projects)?.projects
    }

    /// Every section, or nil when the core could not answer. `viewerId` is who is reading: with
    /// it, Lists drops a public list they do not manage and the two public sections are answered
    /// from the candidates; without it neither public section is drawn. `myTasksBadge` is My
    /// Tasks' number, placed on its entry as every other badge is.
    public static func sidebarSections(lists: [SidebarListInput],
                                       projects: [SidebarProjectInput]?,
                                       myTasksBadge: Int? = nil,
                                       viewerId: String? = nil,
                                       publicSharedLists: [SidebarListInput] = [],
                                       publicLists: [SidebarListInput] = []) -> SidebarSections? {
        try? ask(SidebarRequest(lists: lists, projects: projects, myTasksBadge: myTasksBadge,
                                viewerId: viewerId, publicSharedLists: publicSharedLists,
                                publicLists: publicLists),
                 as: SidebarSections.self)
    }
}

/// My Tasks' synthesised entry: the core's `filters::my_tasks::VIRTUAL_ID`.
private let myTasksVirtualId = "virtual:my-tasks"

private struct SidebarRequest: Encodable {
    let kind = "sidebar"
    let lists: [SidebarListInput]
    let projects: [SidebarProjectInput]?
    let myTasksBadge: Int?
    let viewerId: String?
    let publicSharedLists: [SidebarListInput]
    let publicLists: [SidebarListInput]

    private enum CodingKeys: String, CodingKey {
        case kind, lists, projects, myTasks, badges, viewerId, publicSharedLists, publicLists
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(lists, forKey: .lists)
        // `null`, never omitted: the rule reads absent and null alike, but say it on purpose.
        try container.encode(projects, forKey: .projects)
        if let myTasksBadge {
            try container.encode(SidebarListInput(id: myTasksVirtualId, name: "", projectId: nil,
                                                  listType: nil, isVirtual: true),
                                 forKey: .myTasks)
            try container.encode([myTasksVirtualId: myTasksBadge], forKey: .badges)
        }
        try container.encodeIfPresent(viewerId, forKey: .viewerId)
        try container.encode(publicSharedLists, forKey: .publicSharedLists)
        try container.encode(publicLists, forKey: .publicLists)
    }
}
