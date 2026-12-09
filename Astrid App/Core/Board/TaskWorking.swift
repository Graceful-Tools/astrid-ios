//  TaskWorking.swift
//  ADEV-723: who is on a Doing task, and the one short line its card draws.
//
//  The server serves `working` on an open Doing task held by an agent (web ADEV-733,
//  `lib/tasks/v1-task-working.ts`): the agent, device, session, when the claim began, whether the
//  session is still live, and the pickup comment. Jon, 2026-12-08: the card says only
//  "In progress · 14m" ("Waiting to land · 14m" once the session is over), and a tap opens the
//  task at that comment, where the device and session are. Shared by the iOS and Mac boards.

import Foundation

/// `working` as the server serves it. Decoded leniently: a field this build cannot read is nil,
/// and a `working` that is not an object at all reads as one with nothing in it, so the task
/// carrying it always decodes (one bad field once failed a whole tasks array, `Task.Priority`).
nonisolated struct TaskWorking: Codable, Equatable, Hashable, Sendable {
    var agentName: String?
    var device: String?
    var session: String?
    var sessionUrl: String?
    var since: Date?
    var live: Bool
    var heartbeatAt: Date?
    /// The newest pickup comment, which the card opens.
    var commentId: String?

    init(agentName: String? = nil, device: String? = nil, session: String? = nil,
         sessionUrl: String? = nil, since: Date? = nil, live: Bool = false,
         heartbeatAt: Date? = nil, commentId: String? = nil) {
        self.agentName = agentName
        self.device = device
        self.session = session
        self.sessionUrl = sessionUrl
        self.since = since
        self.live = live
        self.heartbeatAt = heartbeatAt
        self.commentId = commentId
    }

    private enum CodingKeys: String, CodingKey {
        case agentName, device, session, sessionUrl, since, live, heartbeatAt, commentId
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
            self.init()
            return
        }
        self.init(
            agentName: (try? container.decodeIfPresent(String.self, forKey: .agentName)) ?? nil,
            device: (try? container.decodeIfPresent(String.self, forKey: .device)) ?? nil,
            session: (try? container.decodeIfPresent(String.self, forKey: .session)) ?? nil,
            sessionUrl: (try? container.decodeIfPresent(String.self, forKey: .sessionUrl)) ?? nil,
            since: (try? container.decodeIfPresent(Date.self, forKey: .since)) ?? nil,
            live: (try? container.decodeIfPresent(Bool.self, forKey: .live)) ?? false,
            heartbeatAt: (try? container.decodeIfPresent(Date.self, forKey: .heartbeatAt)) ?? nil,
            commentId: (try? container.decodeIfPresent(String.self, forKey: .commentId)) ?? nil
        )
    }
}

nonisolated enum TaskWorkingLine {
    struct Line: Equatable {
        /// "In progress · 14m", or "Waiting to land · 14m".
        let text: String
        /// False once the session is over: the card draws the line muted.
        let live: Bool
        /// The pickup comment a tap opens.
        let commentId: String?
    }

    /// The card's line, or nil. Answers only for an open Doing card whose task carries `working`:
    /// the server stops serving it when the task moves on, and this guard means a stale copy
    /// draws nothing (core `working::task_working` holds the same gate).
    static func line(for task: Task, now: Date = Date()) -> Line? {
        guard !task.completed, task.statusRole == "doing", let working = task.working else { return nil }
        let key = working.live ? "board.card.working_in_progress" : "board.card.working_waiting_to_land"
        let copy = NSLocalizedString(key, comment: "")
        let text: String
        if let since = working.since {
            text = String(format: copy, age(since: since, now: now))
        } else {
            text = copy.replacingOccurrences(of: " · %@", with: "")
        }
        return Line(text: text, live: working.live, commentId: nonEmpty(working.commentId))
    }

    /// How long since `since`, the core's way (`attention::age_label`): whole days, else whole
    /// hours, else whole minutes, never under one minute. Words from the platform's formatter, so
    /// it reads "14m" in English and the reader's own abbreviation elsewhere.
    static func age(since: Date, now: Date, locale: Locale = .current) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        var components = DateComponents()
        let unit: NSCalendar.Unit
        if seconds >= 86_400 {
            components.day = seconds / 86_400
            unit = .day
        } else if seconds >= 3_600 {
            components.hour = seconds / 3_600
            unit = .hour
        } else {
            components.minute = max(1, seconds / 60)
            unit = .minute
        }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = unit
        formatter.maximumUnitCount = 1
        return formatter.string(from: components) ?? ""
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }
}

/// Opening a Doing card from the board lands on its pickup comment (ADEV-723). The board asks
/// before it opens the task; the comment thread takes the request once, when that comment is
/// on screen, and scrolls to it. Opening the task any other way scrolls nowhere.
@MainActor
enum TaskCommentFocus {
    private static var pending: [String: String] = [:]

    /// Ask for `task`'s pickup comment, when its card draws a working line with one.
    static func request(for task: Task) {
        guard let commentId = TaskWorkingLine.line(for: task)?.commentId else {
            pending[task.id] = nil
            return
        }
        pending[task.id] = commentId
    }

    /// The comment to scroll to for `taskId`, at most once.
    static func take(taskId: String) -> String? {
        pending.removeValue(forKey: taskId)
    }

    /// Whether `taskId` has a request waiting, without taking it.
    static func peek(taskId: String) -> String? {
        pending[taskId]
    }

    /// The scroll anchor a comment row carries.
    static func anchor(_ commentId: String) -> String { "comment-\(commentId)" }
}
