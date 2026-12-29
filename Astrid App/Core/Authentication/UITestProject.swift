//  UITestProject.swift
//  A stand-in project with lists and tasks, for a UI test with no account (ADEV-1440).
//  `UITestSession.projectBoardArgument` opens an empty project; with this argument too it holds two
//  lists and three tasks, seeded into the run's scratch cache, and its saved view is kept in memory:
//  offline the real save is refused, and a filter would be put back before a test could see it.

#if DEBUG
import AstridCore
import Foundation

enum UITestProject {
    static let argument = "-uiTestProjectFilters"

    /// Only under the UI-test flag, and only for the stand-in project.
    nonisolated static func isOn(arguments: [String]) -> Bool {
        UITestSession.opensProjectBoard(arguments: arguments) && arguments.contains("-uiTestProjectFilters")
    }

    nonisolated static let isOn = isOn(arguments: ProcessInfo.processInfo.arguments)

    static let lists: [TaskList] = [("ui-test-web", "Web"), ("ui-test-ios", "iOS")].map { id, name in
        var list = TaskList(id: id, name: name)
        list.projectId = UITestSession.projectBoardId
        return list
    }

    static let tasks: [Task] = [
        ("Urgent web task", Task.Priority.high, "ui-test-web"),
        ("Quiet web task", .none, "ui-test-web"),
        ("Quiet iOS task", .none, "ui-test-ios"),
    ].enumerated().map { index, seed in
        var task = Task(id: "ui-test-task-\(index)", title: seed.0)
        task.priority = seed.1
        task.listIds = [seed.2]
        task.updatedAt = Date()
        return task
    }

    /// Put the project in the run's cache, before any service reads it.
    static func seed(_ session: CoreSession) {
        guard isOn else { return }
        var command = CoreCommand(kind: "seedCache")
        command.set("tasks", tasks)
        command.set("lists", lists)
        command.set("projects", [Project(id: UITestSession.projectBoardId, name: "Project")])
        struct Seeded: Decodable { let seeded: Bool }
        _ = try? session.runBlocking(command, as: Seeded.self)
    }

    /// The saved view, as the server would keep it. It starts on the board, as the empty one does.
    private static var view: [String: Any] = ["viewMode": ProjectViewMode.board]

    /// `projectBoardRows` and `saveProjectBoardRows`, answered as the server would.
    static func answer(_ command: CoreCommand) throws -> ProjectBoardRowsService.Answer {
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any]
        view.merge(sent?["view"] as? [String: Any] ?? [:]) { _, new in new }
        let answer: [String: Any] = [
            "projectId": UITestSession.projectBoardId, "savedListIds": NSNull(),
            "rowListIds": lists.map(\.id), "candidateListIds": [String](), "canAddRow": true,
            "view": view, "fromCache": false,
        ]
        return try JSONDecoder().decode(ProjectBoardRowsService.Answer.self,
                                        from: JSONSerialization.data(withJSONObject: answer))
    }
}
#endif
