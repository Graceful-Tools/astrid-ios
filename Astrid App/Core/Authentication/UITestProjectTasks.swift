//  UITestProjectTasks.swift
//  Tasks in the UI tests' stand-in project (ADEV-1439). `-uiTestProjectBoard` opens an empty one,
//  which has nothing to select or drag. With `-uiTestProjectTasks` as well, the run makes a list and
//  a few tasks in its own scratch cache, through the services' usual doors, and the list reads as one
//  of the stand-in project's: only the server can put a list in a project. Debug only.

#if DEBUG
import AstridCore
import Foundation

@MainActor
enum UITestProjectTasks {
    /// Followed by the view the project opens in, `list` or `board`: offline a choice of view goes
    /// back to the last saved one, so a test cannot switch.
    nonisolated static let argument = "-uiTestProjectTasks"
    nonisolated static let listName = "Project list"
    nonisolated static let titles = ["Project task 1", "Project task 2", "Project task 3"]
    nonisolated static let waitedOnTitle = "Order the paint"
    nonisolated static let waitedOnIdentifier = "ADEV-42"

    /// The view named, only under the UI-test flag and with the stand-in project open.
    nonisolated static func viewMode(arguments: [String]) -> String? {
        guard UITestSession.opensProjectBoard(arguments: arguments),
              let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static let viewMode = viewMode(arguments: ProcessInfo.processInfo.arguments)

    /// The run's list, as one of the stand-in project's.
    static func placed(_ lists: [TaskList]) -> [TaskList] {
        guard viewMode != nil else { return lists }
        return lists.map { list in
            guard list.name == listName else { return list }
            var list = list
            list.projectId = UITestSession.projectBoardId
            return list
        }
    }

    private static var isSeeded = false

    static func seedOnce() async {
        guard viewMode != nil, !isSeeded else { return }
        isSeeded = true
        do {
            let list = try await ListService.shared.createList(name: listName)
            // The core too, which answers the cards of the list's own board.
            var command = CoreCommand(kind: "seedCache")
            command.set("lists", placed([list]))
            command.set("projects", [Project(id: UITestSession.projectBoardId, name: "Project")])
            // On no list, so no board draws it: something to wait on that has an id, which only the
            // server gives a task (ADEV-1449).
            command.set("tasks", [Task(id: "ui-test-waited-on", title: waitedOnTitle, identifier: waitedOnIdentifier)])
            struct Seeded: Decodable { let seeded: Bool }
            _ = try await AppCore.shared.session.run(command, as: Seeded.self)
            for title in titles {
                _ = try await TaskService.shared.createTask(listIds: [list.id], title: title)
            }
        } catch {
            AppLog.debug("❌ [UITestProjectTasks] could not seed: \(error)")
        }
    }
}
#endif
