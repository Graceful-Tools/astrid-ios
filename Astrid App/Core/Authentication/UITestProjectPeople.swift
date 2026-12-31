//  UITestProjectPeople.swift
//  A stand-in signed-in person, project and list, for a UI test of the Membership tab's two groups
//  (ADEV-1583). The groups and what may be done to each person are the real core's, asked of the
//  run's scratch cache; only the server's part, adding somebody, is played here.

#if DEBUG
import AstridCore
import Foundation

enum UITestProjectPeople {
    nonisolated static func isOn(arguments: [String]) -> Bool {
        UITestSession.isUITesting(arguments: arguments) && arguments.contains("-uiTestProjectPeople")
    }

    nonisolated static let isOn = isOn(arguments: ProcessInfo.processInfo.arguments)

    static let projectId = "ui-test-people-project"
    static let me = User(id: "ui-test-me", email: "me@example.com", name: "Mia Owner", image: nil)

    static let list: TaskList = {
        var list = TaskList(id: "ui-test-people-list", name: "Design")
        list.ownerId = me.id
        list.owner = me
        list.projectId = projectId
        let guest = User(id: "ui-test-sam", email: "sam@example.com", name: "Sam Guest", image: nil)
        list.listMembers = [ListMember(id: "ui-test-seat", listId: list.id, userId: guest.id, role: "member", user: guest)]
        return list
    }()

    private static func project(adding added: [User] = []) -> Project {
        let cathy = User(id: "ui-test-cathy", email: "cathy@example.com", name: "Cathy Project", image: nil)
        return Project(id: projectId, name: "Launch", ownerId: me.id, owner: me,
                       members: ([cathy] + added).map {
                           ProjectMember(id: "seat-\($0.id)", projectId: projectId, userId: $0.id, role: "member", user: $0)
                       })
    }

    /// Put the project in the run's cache, before any service reads it.
    static func seed(_ session: CoreSession) {
        guard isOn else { return }
        write(project(), to: session)
    }

    /// Somebody added to the project, as the server would answer.
    static func add(email: String, to session: CoreSession) {
        write(project(adding: [User(id: "ui-test-added", email: email, name: email, image: nil)]), to: session)
    }

    private static func write(_ project: Project, to session: CoreSession) {
        var command = CoreCommand(kind: "seedCache")
        command.set("currentUser", me)
        command.set("lists", [list])
        command.set("projects", [project])
        struct Seeded: Decodable { let seeded: Bool }
        _ = try? session.runBlocking(command, as: Seeded.self)
    }
}
#endif
