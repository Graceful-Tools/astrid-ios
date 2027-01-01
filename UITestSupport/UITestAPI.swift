import Foundation
import XCTest

/// Reads what the server persisted, so a journey asserts state rather than pixels (AITD-527).
///
/// A row that shows a tick proves the app drew one. Whether the completion reached the
/// server — through `TaskService.completeTask`, the Outbox and the core — is a separate claim,
/// and until this helper only one test made it, by reopening the task and reading the chip
/// (`TaskDueDateClearUITests`). This asks `/api/v1` directly with the run's own session cookie.
///
/// `docs/API_ENDPOINTS.md` names every path here. It talks to the same host as the app under
/// test (`UITestSessionResource.baseURL`), so a `-uiTestBaseURL` staging run checks staging.
enum UITestAPI {

    struct Task {
        let id: String
        let title: String
        let completed: Bool
        let dueDateTime: String?
        let listIds: [String]
        let description: String
        let priority: Int
        let statusRole: String?
        let repeating: String?

        init?(_ json: [String: Any]) {
            guard let id = json["id"] as? String else { return nil }
            self.id = id
            title = json["title"] as? String ?? ""
            completed = json["completed"] as? Bool ?? false
            dueDateTime = json["dueDateTime"] as? String
            description = json["description"] as? String ?? ""
            priority = json["priority"] as? Int ?? 0
            statusRole = json["statusRole"] as? String
            repeating = json["repeating"] as? String
            if let ids = json["listIds"] as? [String] {
                listIds = ids
            } else {
                listIds = (json["lists"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            }
        }
    }

    struct List {
        let id: String
        let name: String
        /// This user's role on it, from `listMembers` — nil when they are not a member row
        /// (an owner is the list's `ownerId`, not a member).
        let memberRole: String?
        let ownerId: String?

        init?(_ json: [String: Any], userId: String?) {
            guard let id = json["id"] as? String else { return nil }
            self.id = id
            name = json["name"] as? String ?? ""
            ownerId = json["ownerId"] as? String
            let members = json["listMembers"] as? [[String: Any]] ?? []
            memberRole = members.first { member in
                let memberUser = member["userId"] as? String
                    ?? (member["user"] as? [String: Any])?["id"] as? String
                return userId != nil && memberUser == userId
            }?["role"] as? String
        }
    }

    /// Nil without a session — there is nothing to ask the server as.
    static var isAvailable: Bool { UITestSessionResource.sessionCookie != nil }

    static func task(id: String) throws -> Task? {
        let json = try get("/api/v1/tasks/\(id)")
        return (json?["task"] as? [String: Any]).flatMap(Task.init)
    }

    static func tasks(inList listId: String) throws -> [Task] {
        let json = try get("/api/v1/tasks?listId=\(listId)&limit=1000")
        return (json?["tasks"] as? [[String: Any]] ?? []).compactMap(Task.init)
    }

    /// Every task this account can see — its own lists, no list, and the public lists it has.
    static func allTasks() throws -> [Task] {
        let json = try get("/api/v1/tasks?limit=1000")
        return (json?["tasks"] as? [[String: Any]] ?? []).compactMap(Task.init)
    }

    static func lists(userId: String? = nil) throws -> [List] {
        let json = try get("/api/v1/lists")
        return (json?["lists"] as? [[String: Any]] ?? []).compactMap { List($0, userId: userId) }
    }

    static func comments(taskId: String) throws -> [[String: Any]] {
        let json = try get("/api/v1/tasks/\(taskId)/comments")
        return json?["comments"] as? [[String: Any]] ?? []
    }

    /// Polls until the server's copy of the task satisfies `condition`, and returns it.
    ///
    /// A poll, not a single read: the app writes through the Outbox, so the server catches up a
    /// moment after the screen does. The failure names what was last seen, so "never synced"
    /// and "synced the wrong value" read differently.
    @discardableResult
    static func waitForTask(id: String,
                            timeout: TimeInterval = 20,
                            _ what: String,
                            until condition: (Task) -> Bool) throws -> Task {
        let deadline = Date().addingTimeInterval(timeout)
        var last: Task?
        repeat {
            last = try task(id: id)
            if let task = last, condition(task) { return task }
            Thread.sleep(forTimeInterval: 1)
        } while Date() < deadline
        let seen = last.map { "completed=\($0.completed) due=\($0.dueDateTime ?? "nil") lists=\($0.listIds)" }
            ?? "no task"
        throw UITestFailure("Server never showed \(what) for task \(id) within \(Int(timeout))s — last saw \(seen)")
    }

    /// Polls until a task with exactly this title exists and satisfies `condition` — for a task
    /// the journey created, whose id only the server knows.
    @discardableResult
    static func waitForTask(titled title: String,
                            timeout: TimeInterval = 20,
                            _ what: String = "the task",
                            until condition: (Task) -> Bool = { _ in true }) throws -> Task {
        let deadline = Date().addingTimeInterval(timeout)
        var seen: [Task] = []
        repeat {
            seen = try allTasks().filter { $0.title == title }
            if let task = seen.first(where: condition) { return task }
            Thread.sleep(forTimeInterval: 1)
        } while Date() < deadline
        let last = seen.map { "completed=\($0.completed) lists=\($0.listIds)" }.joined(separator: "; ")
        throw UITestFailure("Server never showed \(what) titled \"\(title)\" within \(Int(timeout))s — "
                            + (seen.isEmpty ? "no task with that title" : "last saw \(last)"))
    }

    /// The same poll for a list, by name.
    @discardableResult
    static func waitForList(named name: String, timeout: TimeInterval = 20) throws -> List {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let list = try lists().first(where: { $0.name == name }) { return list }
            Thread.sleep(forTimeInterval: 1)
        } while Date() < deadline
        throw UITestFailure("Server never showed a list named \"\(name)\" within \(Int(timeout))s")
    }

    /// Create a task as this run's account, the way another device would: straight to the server,
    /// never through the app under test (AITD-574).
    @discardableResult
    static func createTask(titled title: String, inList listId: String) throws -> Task {
        let body: [String: Any] = ["title": title, "listIds": [listId]]
        guard let json = try send("POST", "/api/v1/tasks", body: body),
              let task = Task((json["task"] as? [String: Any]) ?? json) else {
            throw UITestFailure("POST /api/v1/tasks answered no task")
        }
        return task
    }

    /// Set a list's completion filter ("incomplete" hides completed; "default" is off), as another
    /// device would (ADEV-1165).
    static func setCompletionFilter(_ value: String, onList id: String) throws {
        guard try send("PUT", "/api/v1/lists/\(id)", body: ["filterCompletion": value]) != nil else {
            throw UITestFailure("PUT /api/v1/lists/\(id) found no list")
        }
    }

    /// A list this run's user is on, in a project they are not in, with a column of its own.
    struct NeighboursBoard {
        let id: String
        let name: String
        let columnRole: String
        let columnName: String
    }

    /// The run's second account names its board list, adds a column to the project and puts this run's
    /// user on that one list (ADEV-1643). The user never holds the project, so the column can only
    /// come from the list.
    static func shareNeighboursBoard(tag: String) throws -> NeighboursBoard {
        guard let neighbour = UITestSessionResource.neighbour, let board = neighbour.fixtures.lists.board,
              let projectId = board.projectId, let email = UITestSessionResource.fixtures?.user?.email else {
            throw UITestFailure("This run has no second account — scripts/lib/uitest-session.sh mints one")
        }
        let name = "Next door \(tag)", column = "Triage \(tag)"
        let added = try send("POST", "/api/v1/projects/\(projectId)/statuses", body: ["name": column], as: neighbour.cookie)
        guard let role = (added?["state"] as? [String: Any])?["role"] as? String else {
            throw UITestFailure("The second account's project took no column")
        }
        guard try send("PUT", "/api/v1/lists/\(board.id)", body: ["name": name], as: neighbour.cookie) != nil else {
            throw UITestFailure("The second account has no board list")
        }
        // Each test shares it; only the first has anybody to add.
        let user = UITestSessionResource.fixtures?.user?.id
        if try !lists(userId: user).contains(where: { $0.id == board.id }) {
            _ = try send("POST", "/api/v1/lists/\(board.id)/members", body: ["email": email], as: neighbour.cookie)
        }
        guard let mine = try lists(userId: user).first(where: { $0.id == board.id }) else {
            throw UITestFailure("The second account's list never reached this run's user")
        }
        let projects = try get("/api/v1/projects")?["projects"] as? [[String: Any]] ?? []
        guard mine.memberRole == "member", !projects.contains(where: { $0["id"] as? String == projectId }) else {
            throw UITestFailure("This run's user should be on that list only, not in its project")
        }
        return NeighboursBoard(id: board.id, name: name, columnRole: role, columnName: column)
    }

    // MARK: - Transport

    /// Rename a task the way another of the account's apps would: the write names a client of
    /// its own (`x-astrid-client-id`), which is what lets the server send the edit to the
    /// account's other open devices live rather than leaving them to the sync timer (AITD-574,
    /// astrid-web AWTD-1497). An unnamed write still reaches them only on that timer.
    static func renameTaskFromAnotherDevice(id: String, to title: String) throws {
        let device = "uitest_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        guard try send("PUT", "/api/v1/tasks/\(id)", body: ["title": title],
                       headers: ["x-astrid-client-id": device]) != nil else {
            throw UITestFailure("PUT /api/v1/tasks/\(id) found no task")
        }
    }

    /// Comment as another of the account's devices would, so this one hears it live (ADEV-1676).
    static func addCommentFromAnotherDevice(_ content: String, taskId: String) throws {
        let device = "uitest_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        guard try send("POST", "/api/v1/tasks/\(taskId)/comments", body: ["content": content, "type": "TEXT"],
                       headers: ["x-astrid-client-id": device]) != nil else {
            throw UITestFailure("POST /api/v1/tasks/\(taskId)/comments found no task")
        }
    }

    private static func get(_ path: String) throws -> [String: Any]? {
        try send("GET", path)
    }

    private static func send(_ method: String, _ path: String,
                             body: [String: Any]? = nil,
                             headers: [String: String] = [:],
                             as account: String? = nil) throws -> [String: Any]? {
        guard let cookie = account ?? UITestSessionResource.sessionCookie else {
            throw UITestFailure("UITestAPI needs a session — run `npm run test:ui`, which mints one")
        }
        guard let url = URL(string: UITestSessionResource.baseURL + path) else {
            throw UITestFailure("Bad API URL: \(UITestSessionResource.baseURL + path)")
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let done = DispatchSemaphore(value: 0)
        var result: (Data?, URLResponse?, Error?)
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            result = (data, response, error)
            done.signal()
        }.resume()
        guard done.wait(timeout: .now() + 20) == .success else {
            throw UITestFailure("\(method) \(path) timed out")
        }
        if let error = result.2 { throw UITestFailure("\(method) \(path) failed: \(error.localizedDescription)") }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard (200..<300).contains(status), let data = result.0 else {
            throw UITestFailure("\(method) \(path) answered \(status)")
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
