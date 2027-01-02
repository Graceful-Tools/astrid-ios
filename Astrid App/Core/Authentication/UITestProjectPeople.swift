//  UITestProjectPeople.swift
//  A stand-in signed-in person, project and list, for a UI test of the Membership tab's two groups
//  (ADEV-1583), of a project admin with no seat on the list (ADEV-1631), and of Project settings'
//  Members tab (ADEV-1679). The groups and what may be done to each person are the real core's, asked
//  of the run's scratch cache; only the server's part, changing who is in the project, is played here.

#if DEBUG
import AstridCore
import Foundation

enum UITestProjectPeople {
    nonisolated static func isOn(arguments: [String]) -> Bool {
        UITestSession.isUITesting(arguments: arguments) && arguments.contains("-uiTestProjectPeople")
    }

    nonisolated static let isOn = isOn(arguments: ProcessInfo.processInfo.arguments)

    /// The signed-in person is an admin of the project, and Sam owns both it and the list.
    private static let isProjectAdmin = ProcessInfo.processInfo.arguments.contains("-uiTestProjectAdmin")

    static let projectId = "ui-test-people-project"
    static let me = User(id: "ui-test-me", email: "me@example.com", name: "Mia Owner", image: nil)
    private static let sam = User(id: "ui-test-sam", email: "sam@example.com", name: "Sam Guest", image: nil)
    private static let owner = isProjectAdmin ? sam : me

    static let list: TaskList = {
        var list = TaskList(id: "ui-test-people-list", name: "Design")
        list.ownerId = owner.id
        list.owner = owner
        list.projectId = projectId
        list.listMembers = isProjectAdmin ? [] : [
            ListMember(id: "ui-test-seat", listId: list.id, userId: sam.id, role: "member", user: sam),
        ]
        return list
    }()

    /// The project's second list, so an agent in the project can be seen on both (ADEV-1685).
    static let secondList: TaskList = {
        var list = TaskList(id: "ui-test-people-copy", name: "Copy")
        list.ownerId = owner.id
        list.owner = owner
        list.projectId = projectId
        return list
    }()

    /// The agent everybody shares, as the server would offer it.
    static let sharedAgent: User = {
        var agent = User(id: "ui-test-agent", email: "claude@example.com", name: "Claude Shared", image: nil)
        agent.isAIAgent = true
        agent.aiAgentType = "claude_agent"
        return agent
    }()

    /// Everybody in the project but its owner, as the server holds them during the run.
    private static var seats: [(user: User, role: String)] = {
        let cathy = User(id: "ui-test-cathy", email: "cathy@example.com", name: "Cathy Project", image: nil)
        return [(cathy, "member")] + (isProjectAdmin ? [(me, "admin")] : [])
    }()

    private static var project: Project {
        Project(id: projectId, name: "Launch", ownerId: owner.id, owner: owner, members: seats.map {
            ProjectMember(id: "seat-\($0.user.id)", projectId: projectId, userId: $0.user.id, role: $0.role, user: $0.user)
        })
    }

    /// Put the project in the run's cache, before any service reads it.
    static func seed(_ session: CoreSession) {
        guard isOn else { return }
        write(to: session)
    }

    /// Somebody added to the project, as the server would answer.
    static func add(email: String, role: String, to session: CoreSession) {
        seats.append((email == sharedAgent.email ? sharedAgent
            : User(id: "ui-test-added", email: email, name: email, image: nil), role))
        write(to: session)
    }

    static func setRole(_ role: String, userId: String, to session: CoreSession) {
        seats = seats.map { $0.user.id == userId ? ($0.user, role) : $0 }
        write(to: session)
    }

    static func remove(userId: String, from session: CoreSession) {
        seats.removeAll { $0.user.id == userId }
        write(to: session)
    }

    private static func write(to session: CoreSession) {
        var command = CoreCommand(kind: "seedCache")
        command.set("currentUser", me)
        command.set("lists", [list, secondList])
        command.set("projects", [project])
        struct Seeded: Decodable { let seeded: Bool }
        _ = try? session.runBlocking(command, as: Seeded.self)
    }
}
#endif
