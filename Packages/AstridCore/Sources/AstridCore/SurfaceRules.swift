import Foundation

// The empty list and the surface header, decided once in astrid-core (`emptyState` and
// `surfaceHeader`, core ADEV-945; the Apple side is ADEV-958). The clients draw the art and say
// the key, and draw the control each id names in the order the core gives.

/// What an empty list or project says — core's `emptyState` rule.
public struct EmptyStateRequest: Encodable, Equatable, Sendable {
    public enum Surface: String, Encodable, Sendable { case list, project }
    /// The system lists that have a line of their own.
    public enum SystemList: String, Encodable, Sendable { case today, myTasks, assigned, notInList, `public` }

    let kind = "emptyState"
    public var surface: Surface
    public var system: SystemList?
    public var `public`: Bool
    /// People on the list, the owner included. More than one makes it shared.
    public var memberCount: Int
    /// Browsing a featured list read-only, to copy it.
    public var featured: Bool
    /// How many lists a project holds. Ignored for a list.
    public var listCount: Int
    public var listName: String?
    public var canAdd: Bool
    /// There are tasks here, and a filter or a search hides every one of them (core ADEV-1518).
    public var filtered: Bool

    public init(surface: Surface, system: SystemList? = nil, public: Bool = false, memberCount: Int = 0,
                featured: Bool = false, listCount: Int = 0, listName: String? = nil, canAdd: Bool = true,
                filtered: Bool = false) {
        self.surface = surface
        self.system = system
        self.public = `public`
        self.memberCount = memberCount
        self.featured = featured
        self.listCount = listCount
        self.listName = listName
        self.canAdd = canAdd
        self.filtered = filtered
    }

    private enum CodingKeys: String, CodingKey {
        case kind, surface, system, `public`, memberCount, featured, listCount, listName, canAdd, filtered
    }
}

/// The core's answer: an `empty.*` key, the name `empty.default` says, the art, and whether the
/// add-task prompt stays under the words.
public struct EmptyStateAnswer: Decodable, Equatable, Sendable {
    public let messageKey: String
    public let listName: String?
    public let art: String
    public let showAddPrompt: Bool

    public init(messageKey: String, listName: String? = nil, art: String = "astrid", showAddPrompt: Bool) {
        self.messageKey = messageKey
        self.listName = listName
        self.art = art
        self.showAddPrompt = showAddPrompt
    }
}

/// How wide Astrid is beside an empty state's bubble — core's `emptyArt` rule (ADEV-1356).
private struct EmptyArtRequest: Encodable {
    let kind = "emptyArt"
    let rowWidth: Double

    private enum CodingKeys: String, CodingKey { case kind, rowWidth }
}

private struct EmptyArtAnswer: Decodable {
    let art: Double
}

/// What a header sits on — core's `surfaceHeader` rule.
public struct SurfaceHeaderRequest: Encodable, Equatable, Sendable {
    public enum Surface: String, Encodable, Sendable { case list, systemList, savedView, project }
    public enum View: String, Encodable, Sendable { case list, board }
    public enum Width: String, Encodable, Sendable { case compact, regular }

    let kind = "surfaceHeader"
    public var surface: Surface
    public var view: View
    public var width: Width
    /// The viewer owns or administers the list (or the project).
    public var canManage: Bool
    /// The viewer has a role on the list without administering it. Only a public list asks: a
    /// passer-by (no role) gets no gear (ADEV-997).
    public var member: Bool
    public var `public`: Bool
    /// Browsing someone else's featured list, read-only.
    public var featured: Bool
    /// The sidebar is collapsed (a wide screen).
    public var sidebarCollapsed: Bool
    /// The list's messages are not pinned in their own pane beside it.
    public var chatPaneHidden: Bool
    /// The list can be drawn as a board. A project always can.
    public var hasBoard: Bool
    /// A project's settings are offered (Project Mode is on).
    public var projectModeOffered: Bool

    public init(surface: Surface, view: View = .list, width: Width = .regular, canManage: Bool = false,
                member: Bool = false, public: Bool = false, featured: Bool = false,
                sidebarCollapsed: Bool = false, chatPaneHidden: Bool = false, hasBoard: Bool = false,
                projectModeOffered: Bool = true) {
        self.surface = surface
        self.view = view
        self.width = width
        self.canManage = canManage
        self.member = member
        self.public = `public`
        self.featured = featured
        self.sidebarCollapsed = sidebarCollapsed
        self.chatPaneHidden = chatPaneHidden
        self.hasBoard = hasBoard
        self.projectModeOffered = projectModeOffered
    }

    private enum CodingKeys: String, CodingKey {
        case kind, surface, view, width, canManage, member, `public`, featured, sidebarCollapsed, chatPaneHidden,
             hasBoard, projectModeOffered
    }
}

/// One header control, in the core's order. A newer core's id this build does not know is kept
/// as `.unknown`, so the caller can skip it instead of failing the whole header.
public struct HeaderControl: Decodable, Equatable, Sendable {
    public enum ID: String, Decodable, Sendable {
        /// `share` and `chatToggle` left the header in ADEV-997, a board's `fullScreen` in
        /// ADEV-1159 (a core that still sends them decodes them as `.unknown`).
        case sidebarToggle, title, copy, viewSwitch, funnel, gear, unknown

        public init(from decoder: Decoder) throws {
            self = ID(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let id: ID
    /// What it opens: `sidebar`, `copyList`, `view`, `sortAndFilters`,
    /// `listSettings`, `projectSettings`. Absent for the title.
    public let opens: String?

    public init(_ id: ID, opens: String? = nil) {
        self.id = id
        self.opens = opens
    }
}

extension CoreRules {
    /// What an empty list or project says (core `emptyState`, ADEV-945).
    public static func emptyState(_ request: EmptyStateRequest) throws -> EmptyStateAnswer {
        try ask(request, as: EmptyStateAnswer.self)
    }

    /// The art's width at the comfortable density, in a row (art, gap and bubble, no side margins)
    /// this wide: it gives way on a narrow phone so a long word fits (core `emptyArt`, ADEV-1356).
    public static func emptyArt(rowWidth: Double) throws -> Double {
        try ask(EmptyArtRequest(rowWidth: rowWidth), as: EmptyArtAnswer.self).art
    }

    /// The header's controls, in order (core `surfaceHeader`, ADEV-945).
    public static func surfaceHeader(_ request: SurfaceHeaderRequest) throws -> [HeaderControl] {
        try ask(request, as: [HeaderControl].self)
    }
}
