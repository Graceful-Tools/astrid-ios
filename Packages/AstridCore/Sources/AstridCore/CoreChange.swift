import Foundation

/// What moved in the core's cache — `astrid_core::realtime::Change`, as `Change::to_json` spells it.
public enum CoreChange: Equatable, Sendable {
    /// A task moved. `listIds` names the lists it is in and any it just left (core b83f179);
    /// **empty means the core could not say**, which is "refresh anyway", never "no list".
    case task(id: String, listIds: [String])
    case list(id: String)
    case comments(taskId: String)
    case chat(channelId: String)
    /// An agent starting or stopping a reply, in a list's chat (`channelId`) or on a task's
    /// comments (`taskId`); `agentName` is what the indicator says.
    case agentTyping(channelId: String?, taskId: String?, agentName: String?, active: Bool)
    /// The person's own computer took, let go of or answered a message in this channel (core
    /// ADEV-1286): ask `chatComputer` again.
    case chatComputer(channelId: String)
    case settings
    case remindersDue
    /// Something the live stream could not describe changed: ask for a sync pass.
    case needsSync
    /// A pass nobody asked for brought these into the cache. Both empty means it could not say
    /// which, and whatever is on screen should be read again.
    case synced(taskIds: [String], listIds: [String])
    /// The Outbox settled some writes — delivered, or refused for good — and these are what they
    /// touched, with the journal's counts (AITD-454).
    case delivered(CoreDelivery)
    case notifications
    /// The live stream connected (`true`) or dropped. `paused` means it is down because nobody is
    /// using the app (core ADEV-1673), not because it failed: poll nothing.
    case stream(live: Bool, paused: Bool)
    /// The stream is connected again and has asked for what it missed (core ADEV-1673).
    /// `readEverything` means some of that is gone from the server: read open threads and chats again.
    case streamResumed(readEverything: Bool)
    /// A task's goal links, estimate or experiment results moved in the cache (core ADEV-285):
    /// ask `getTaskGoalLinks`, `getTaskEstimate` or `getTaskExperiment` again.
    case taskGoalSignals(taskId: String)
    /// The server refused the session on a background pass or the live stream (core ADEV-1336), at
    /// most once a minute. Not proof that it is over: ask the server about the session.
    case sessionRefused
    /// A change this build does not know — a newer core. Treated as "read everything again".
    case unknown(String)

    /// Read one `{"change":…}` object. Never fails: something unreadable is `unknown`.
    public init(json: String) {
        struct Wire: Decodable {
            let change: String
            let id: String?
            let taskId: String?
            let channelId: String?
            let active: Bool?
            let agentName: String?
            let taskIds: [String]?
            let listIds: [String]?
            let live: Bool?
            let paused: Bool?
            let readEverything: Bool?
            let commentTaskIds: [String]?
            let channelIds: [String]?
            let undescribed: Bool?
            let pending: Int?
            let running: Int?
            let failed: Int?
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)) else {
            self = .unknown(json)
            return
        }
        switch wire.change {
        case "task": self = wire.id.map { .task(id: $0, listIds: wire.listIds ?? []) } ?? .unknown(json)
        case "list": self = wire.id.map { .list(id: $0) } ?? .unknown(json)
        case "comments": self = wire.taskId.map { .comments(taskId: $0) } ?? .unknown(json)
        case "chat": self = wire.channelId.map { .chat(channelId: $0) } ?? .unknown(json)
        case "agentTyping" where wire.channelId != nil || wire.taskId != nil:
            self = .agentTyping(channelId: wire.channelId, taskId: wire.taskId,
                                agentName: wire.agentName, active: wire.active ?? false)
        case "chatComputer": self = wire.channelId.map { .chatComputer(channelId: $0) } ?? .unknown(json)
        case "settings": self = .settings
        case "remindersDue": self = .remindersDue
        case "needsSync": self = .needsSync
        case "synced": self = .synced(taskIds: wire.taskIds ?? [], listIds: wire.listIds ?? [])
        case "delivered":
            self = .delivered(CoreDelivery(
                taskIds: wire.taskIds ?? [], listIds: wire.listIds ?? [],
                commentTaskIds: wire.commentTaskIds ?? [], channelIds: wire.channelIds ?? [],
                // A delivery that names nothing it touched and does not say it touched nothing
                // came from a core this build does not understand: read everything again.
                undescribed: wire.undescribed ?? true,
                pending: wire.pending ?? 0, running: wire.running ?? 0, failed: wire.failed ?? 0))
        case "notifications": self = .notifications
        case "stream": self = .stream(live: wire.live ?? false, paused: wire.paused ?? false)
        // Unsaid, it could not say: reading too much is the safe answer.
        case "streamResumed": self = .streamResumed(readEverything: wire.readEverything ?? true)
        case "taskGoalSignals": self = wire.id.map { .taskGoalSignals(taskId: $0) } ?? .unknown(json)
        case "sessionRefused": self = .sessionRefused
        default: self = .unknown(json)
        }
    }
}

/// What one Outbox drain settled (`astrid_core::outbox::Delivery`), and the journal's counts after it.
public struct CoreDelivery: Equatable, Sendable {
    /// Tasks written, temporary and real ids both for a create.
    public var taskIds: [String]
    public var listIds: [String]
    /// Tasks whose comment threads moved.
    public var commentTaskIds: [String]
    public var channelIds: [String]
    /// Something settled that the core could not describe: refresh everything shown.
    public var undescribed: Bool
    public var pending: Int
    public var running: Int
    public var failed: Int

    public init(taskIds: [String], listIds: [String], commentTaskIds: [String], channelIds: [String],
                undescribed: Bool, pending: Int, running: Int, failed: Int) {
        self.taskIds = taskIds
        self.listIds = listIds
        self.commentTaskIds = commentTaskIds
        self.channelIds = channelIds
        self.undescribed = undescribed
        self.pending = pending
        self.running = running
        self.failed = failed
    }
}
