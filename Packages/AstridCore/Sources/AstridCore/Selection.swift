import Foundation

/// The selected tasks, by id — astrid-core's `selection::Selection` (ADEV-696, ADEV-706).
///
/// Bulk edit is not a mode: the selection grows from one task to several and every action that
/// works on one task works on all of them. `focus` is the task last selected, which the detail
/// pane keeps showing; `anchor` is where a Shift range starts.
public struct TaskSelection: Codable, Equatable, Sendable {
    public var ids: [String]
    public var anchor: String?
    public var focus: String?

    public init(ids: [String] = [], anchor: String? = nil, focus: String? = nil) {
        self.ids = ids
        self.anchor = anchor
        self.focus = focus
    }

    public var count: Int { ids.count }
}

/// One input that changes the selection — `selection::Gesture`.
public enum SelectionGesture: Equatable, Sendable {
    /// A plain click: back to one task.
    case click(id: String)
    /// Shift+click: the range from the anchor, over the displayed sequence.
    case extend(id: String)
    /// Shift+arrow.
    case step(SelectionDirection)
    /// Cmd/Ctrl+click: add or take out one task.
    case toggle(id: String)
    /// Escape: back to the focused task alone.
    case clear
    /// The view changed: drop what is no longer shown.
    case refresh
}

public enum SelectionDirection: String, Encodable, Sendable { case up, down }

/// The actions that work on a whole selection — `selection::Action`.
public enum SelectionPlanAction: Equatable, Sendable {
    case complete, reopen, setPriority, setDueDate, setAssignee, addToList, removeFromList
    /// `waiting`: the column is Waiting. `namesCondition`: the move itself carries a date or blocker.
    case moveToColumn(waiting: Bool, namesCondition: Bool)
    case close, delete
}

/// What the shell knows about one selected task — `selection::Target`.
public struct SelectionTarget: Encodable, Equatable, Sendable {
    public let id: String
    public let canEdit: Bool
    public let found: Bool
    public let hasWaitCondition: Bool

    public init(id: String, canEdit: Bool = true, found: Bool = true, hasWaitCondition: Bool = false) {
        self.id = id
        self.canEdit = canEdit
        self.found = found
        self.hasWaitCondition = hasWaitCondition
    }
}

/// Which selected tasks an action reaches, and which it skips and why — `selection::Plan`.
public struct SelectionPlan: Decodable, Equatable, Sendable {
    public enum Reason: String, Decodable, Sendable {
        case cannotEdit, needsWaitCondition, notFound
    }
    public struct Skipped: Decodable, Equatable, Sendable {
        public let id: String
        public let reason: Reason
    }
    public struct ReasonCount: Decodable, Equatable, Sendable {
        public let reason: Reason
        public let count: Int
    }
    /// The data for the one line a shell says; the wording is the shell's.
    public struct Notice: Decodable, Equatable, Sendable {
        public let skipped: Int
        public let reasons: [ReasonCount]
    }

    public let applied: [String]
    public let skipped: [Skipped]
    public let notice: Notice?
}

extension CoreRules {
    /// The selection after one gesture. `displayed` is the one sequence it happens in (a list, or
    /// one board column) — a range never leaves it; `visible` is everything on screen.
    public static func selection(
        _ selection: TaskSelection, _ gesture: SelectionGesture, displayed: [String],
        visible: [String]? = nil
    ) throws -> TaskSelection {
        try ask(SelectionRequest(selection: selection, gesture: gesture, displayed: displayed,
                                 visible: visible),
                as: TaskSelection.self)
    }

    /// Which of `targets` the action applies to. Each task answers for itself.
    public static func selectionPlan(
        _ action: SelectionPlanAction, targets: [SelectionTarget]
    ) throws -> SelectionPlan {
        try ask(SelectionPlanRequest(action: action, targets: targets), as: SelectionPlan.self)
    }
}

private struct SelectionRequest: Encodable {
    let kind = "selection"
    let selection: TaskSelection
    let gesture: SelectionGesture
    let displayed: [String]
    let visible: [String]?
}

private struct SelectionPlanRequest: Encodable {
    let kind = "selectionPlan"
    let action: SelectionPlanAction
    let targets: [SelectionTarget]
}

extension SelectionGesture: Encodable {
    private enum Keys: String, CodingKey { case kind, id, direction }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .click(let id): try c.encode("click", forKey: .kind); try c.encode(id, forKey: .id)
        case .extend(let id): try c.encode("extend", forKey: .kind); try c.encode(id, forKey: .id)
        case .toggle(let id): try c.encode("toggle", forKey: .kind); try c.encode(id, forKey: .id)
        case .step(let d): try c.encode("step", forKey: .kind); try c.encode(d, forKey: .direction)
        case .clear: try c.encode("clear", forKey: .kind)
        case .refresh: try c.encode("refresh", forKey: .kind)
        }
    }
}

extension SelectionPlanAction: Encodable {
    private enum Keys: String, CodingKey { case kind, waiting, namesCondition }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        let kind: String
        switch self {
        case .complete: kind = "complete"
        case .reopen: kind = "reopen"
        case .setPriority: kind = "setPriority"
        case .setDueDate: kind = "setDueDate"
        case .setAssignee: kind = "setAssignee"
        case .addToList: kind = "addToList"
        case .removeFromList: kind = "removeFromList"
        case .close: kind = "close"
        case .delete: kind = "delete"
        case .moveToColumn(let waiting, let namesCondition):
            kind = "moveToColumn"
            try c.encode(waiting, forKey: .waiting)
            try c.encode(namesCondition, forKey: .namesCondition)
        }
        try c.encode(kind, forKey: .kind)
    }
}
