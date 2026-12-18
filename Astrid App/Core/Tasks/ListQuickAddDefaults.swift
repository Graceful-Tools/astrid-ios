//  ListQuickAddDefaults.swift
//  A new task's defaults — priority, due date/time, repeat, assignee, privacy — for every platform,
//  answered by astrid-core's `quickAddDefaults` rule (AITD-646).
//
//  This replaced `NewTaskDefaults.swift`, the Swift copy of the rule. What is left here is the
//  `TaskList` → wire mapping and nothing that decides: a default only fills a gap, and anything the
//  person typed or chose wins — the core's rule, not this file's.
import AstridCore
import Foundation

enum ListQuickAddDefaults {

    /// What a task added to `list` starts out as. `nil` list = My Tasks and the other views, which
    /// have no defaults; the creator is still the fallback assignee there.
    ///
    /// Pass `priority` / `assigneeId` only when the person has picked one — passing it is what
    /// makes the field said. `"unassigned"` is a choice of nobody.
    static func resolve(_ list: TaskList?, currentUserId: String?, priority: Int? = nil,
                        assigneeId: String? = nil, now: Date = Date(),
                        timeZone: TimeZone = .current) -> QuickAddDefaults {
        do {
            return try CoreRules.quickAddDefaults(
                list: list.map(wire), userId: currentUserId, now: now, timeZone: timeZone,
                priority: priority, assigneeId: assigneeId)
        } catch {
            // Only an impossible UTC offset is refused. Add the task with nothing filled in rather
            // than refuse to add it.
            AppLog.debug("❌ [ListQuickAddDefaults] quickAddDefaults failed: \(error)")
            return QuickAddDefaults(priority: priority ?? 0, assigneeId: nil, dueDateTime: nil,
                                    isAllDay: true, repeating: nil, isPrivate: false)
        }
    }

    /// The list's default time of day, for putting a FIRST date on an existing task — which takes
    /// the list's time, not the clock's. `nil` when the list has none (dates on it are all-day).
    ///
    /// Asked of the same rule: a list with only a time default makes a task due today at that
    /// time, so the core's reading of `HH:mm` is the one used and no Swift parser survives.
    static func timeOfDay(_ defaultDueTime: String?, now: Date = Date(),
                          timeZone: TimeZone = .current) -> (hour: Int, minute: Int)? {
        guard let defaultDueTime, !defaultDueTime.isEmpty else { return nil }
        let probe = QuickAddList(id: "time-of-day", name: "", defaultDueTime: defaultDueTime)
        guard let answer = try? CoreRules.quickAddDefaults(list: probe, userId: nil, now: now,
                                                           timeZone: timeZone),
              let due = answer.dueDateTime, !answer.isAllDay else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: due)
        guard let hour = parts.hour, let minute = parts.minute else { return nil }
        return (hour, minute)
    }

    /// The assignee a list whose default is `defaultAssigneeId` gives a new task — for a control
    /// that holds only that field. `nil` is the creator, `"unassigned"` nobody (the core's reading).
    static func assignee(listDefault defaultAssigneeId: String?, currentUserId: String?) -> String? {
        let probe = QuickAddList(id: "assignee", name: "", defaultAssigneeId: defaultAssigneeId)
        return (try? CoreRules.quickAddDefaults(list: probe, userId: currentUserId))?.assigneeId
    }

    // MARK: - iOS quick add (ADEV-953)

    /// What iOS quick add creates. Every default is the core's answer; what the person picked on
    /// the checkbox or typed into the title only fills in over it.
    struct Fields: Equatable {
        var priority: Int
        var assigneeId: String?
        /// The due date; a date alone is all-day.
        var whenDate: Date?
        /// The same instant when the task is timed, nil when all-day.
        var whenTime: Date?
        var isPrivate: Bool
        var repeating: String?
    }

    /// The draft the quick-add checkbox previews and the task `addTask` creates.
    ///
    /// - `list` nil is My Tasks: `myTasks`' filter stands in for its defaults (one priority
    ///   filtered, a due-day filter), asked of the same core rule, so iOS keeps adding a task the
    ///   view will show and no Swift date maths survives.
    /// - `chosenAssigneeId`: the checkbox's pick, `"unassigned"` for nobody, nil for not picked.
    /// - `parsed…`: what the smart parser read from the title. A typed date is all-day.
    static func quickAddFields(list: TaskList?, myTasks: MyTasksPreferences?, currentUserId: String?,
                               chosenPriority: Int? = nil, chosenAssigneeId: String? = nil,
                               parsedPriority: Int? = nil, parsedDue: Date? = nil,
                               parsedRepeating: String? = nil, now: Date = Date(),
                               timeZone: TimeZone = .current) -> Fields {
        let wired = list.map(wire) ?? myTasks.flatMap(myTasksDefaults)
        let answer: QuickAddDefaults
        do {
            answer = try CoreRules.quickAddDefaults(
                list: wired, userId: currentUserId, now: now, timeZone: timeZone,
                priority: parsedPriority ?? chosenPriority, assigneeId: chosenAssigneeId)
        } catch {
            AppLog.debug("❌ [ListQuickAddDefaults] quickAddDefaults failed: \(error)")
            answer = QuickAddDefaults(priority: parsedPriority ?? chosenPriority ?? 0, assigneeId: nil,
                                      dueDateTime: nil, isAllDay: true, repeating: nil, isPrivate: false)
        }
        let due = parsedDue ?? answer.dueDateTime
        let timed = parsedDue == nil && !answer.isAllDay
        return Fields(priority: answer.priority, assigneeId: answer.assigneeId,
                      whenDate: due, whenTime: timed ? due : nil,
                      isPrivate: answer.isPrivate, repeating: parsedRepeating ?? answer.repeating)
    }

    /// My Tasks' filter, read as the defaults of a list it is not.
    private static func myTasksDefaults(_ prefs: MyTasksPreferences) -> QuickAddList? {
        let priorities = prefs.filterPriority ?? []
        let due = prefs.filterDueDate.flatMap { $0 == "all" || $0.isEmpty ? nil : $0 }
        guard priorities.count == 1 || due != nil else { return nil }
        return QuickAddList(id: "my-tasks", name: "",
                            defaultPriority: priorities.count == 1 ? priorities[0] : nil,
                            defaultDueDate: due)
    }

    private static func wire(_ list: TaskList) -> QuickAddList {
        QuickAddList(id: list.id, name: list.name, defaultPriority: list.defaultPriority,
                     defaultRepeating: list.defaultRepeating, defaultAssigneeId: list.defaultAssigneeId,
                     defaultDueDate: list.defaultDueDate, defaultDueTime: list.defaultDueTime,
                     defaultIsPrivate: list.defaultIsPrivate)
    }
}
