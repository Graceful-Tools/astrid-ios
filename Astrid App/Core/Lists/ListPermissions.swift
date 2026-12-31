import AstridCore
import Foundation

/// What one person may do with one comment: the answer of `ListPermissions.commentAccess`.
struct CommentAccess: Decodable, Equatable {
    let canEdit: Bool
    let canDelete: Bool

    static let none = CommentAccess(canEdit: false, canDelete: false)
}

/// Who may do what with a list (Task da56d096) — answered by astrid-core.
///
/// Permission decisions are a cross-platform contract with Web (see astrid-web
/// `docs/PRODUCT_CONTRACT.md`): astrid-core's `permissions` runs web's own rules, locked by the
/// contract fixture generated from `lib/list-permissions.ts`. This type is the Swift face of that
/// answer and holds no rule of its own. The Swift copy it replaced matched roles case-sensitively
/// and only on `userId`, so members written as `MEMBER` by an old endpoint were locked out on Apple
/// only (astrid-core `docs/CONTRACTS.md` D6).
enum ListPermissions {

    /// Everything `userId` may do with `list` by the list's own seats — how the server decides
    /// deleting it. Its settings, its people and its tasks also count its project: `projectAccess`.
    static func access(_ list: TaskList, userId: String?) -> ListAccess {
        CoreRules.listAccess(of: AccessFields(list), userId: userId)
    }

    /// What `userId` may do with `list`, and with `task` when one is given, with the list's project
    /// joined as core's `access_in` does. With no seat on the list, a project's owner and members
    /// add and edit its tasks (ADEV-1527, core ADEV-1507 and ADEV-1514), and its owner and admins
    /// change its settings (ADEV-1631, core ADEV-1625).
    private static func projectAccess(_ list: TaskList, userId: String?, task: Task? = nil) -> ListAccess {
        CoreRules.listAccess(of: AccessFields(list, project: ProjectSeats.of([list]).first),
                             userId: userId, taskCreatorId: task?.effectiveCreatorId)
    }

    /// Who is in a project, in its wire shape: what the core needs to count a project role on one
    /// of its lists. Read from the projects this device holds, so no caller can forget them and
    /// have the core silently refuse a project member.
    struct ProjectSeats: Encodable {
        struct Member: Encodable {
            let userId: String
            let role: String
        }
        let id: String
        let name: String
        let ownerId: String?
        let members: [Member]

        /// The projects `lists` are in.
        static func of(_ lists: [TaskList]) -> [ProjectSeats] {
            let ids = Set(lists.compactMap(\.projectId))
            guard !ids.isEmpty else { return [] }
            return ProjectService.shared.projects.filter { ids.contains($0.id) }.map { project in
                ProjectSeats(id: project.id, name: project.name, ownerId: project.ownerId ?? project.owner?.id,
                             members: (project.members ?? []).map { Member(userId: $0.userId, role: $0.role) })
            }
        }
    }

    /// The part of a list that decides access, in its wire shape — all the core reads. A list can
    /// carry its whole task array, and a row asks this once per task.
    private struct AccessFields: Encodable {
        struct Ref: Encodable { let id: String }
        struct Member: Encodable {
            let userId: String
            let role: String?
            let user: Ref?
        }
        let ownerId: String?
        let owner: Ref?
        let privacy: String?
        let publicListType: String?
        let listMembers: [Member]
        /// Only on questions a project role answers too (`projectAccess`).
        let project: ProjectSeats?

        /// A list this device made names its maker as owner in the core's cache before the server
        /// answers (ADEV-881, ADEV-903), so nothing is filled in here.
        init(_ list: TaskList, project: ProjectSeats? = nil) {
            self.project = project
            ownerId = list.ownerId
            owner = list.owner.map { Ref(id: $0.id) }
            privacy = list.privacy?.rawValue
            publicListType = list.publicListType
            listMembers = (list.listMembers ?? []).map {
                Member(userId: $0.userId, role: $0.role, user: $0.user.map { Ref(id: $0.id) })
            }
        }
    }

    /// May this user open the list's settings at all? Anyone with a real role (owner, admin,
    /// member): a plain member gets Sort & Filters and Membership, to see the roster or leave.
    /// A passer-by on a public list has no role here (ADEV-955). Somebody on the list through its
    /// project has one, and finds the roster and Leave project there (ADEV-1583).
    /// `countsProject`: once the server treats a project's people as the list's (`project_members`).
    /// Whoever may change the settings gets in either way (ADEV-1631).
    @MainActor static func canOpenSettings(_ list: TaskList, userId: String?,
                                countsProject: Bool? = nil) -> Bool {
        let theirs = projectAccess(list, userId: userId)
        if theirs.canManage { return true }
        return (countsProject ?? ProjectPeople.isOffered ? theirs : access(list, userId: userId)).hasExplicitRole
    }

    /// Does this list have messages for this user (ADEV-1344)? Anyone with a role on it, and anyone
    /// on a public list everyone may add to. Someone else's copy-only list has none: the server
    /// refuses its channel, so nothing offers Messages there. Web's `userCanRequestListChatChannel`,
    /// except that a list not loaded yet and a signed-out user (whom the panel asks to sign in) keep
    /// them.
    @MainActor static func hasMessages(_ list: TaskList?, userId: String?,
                            countsProject: Bool? = nil) -> Bool {
        guard let list, let userId else { return true }
        let theirs = countsProject ?? ProjectPeople.isOffered ? projectAccess(list, userId: userId) : access(list, userId: userId)
        return theirs.hasExplicitRole || theirs.canEditTasks
    }

    /// May this user change the list's settings — name, image, defaults, filters, sharing?
    /// The list's owner or admin, or its project's.
    static func canEditSettings(_ list: TaskList, userId: String?) -> Bool {
        projectAccess(list, userId: userId).canManage
    }

    /// May this user make their view the list's default for everyone? One of its settings, so asked
    /// the same way.
    static func canSetDefaultView(_ list: TaskList, userId: String?) -> Bool {
        projectAccess(list, userId: userId).canSetDefaultView
    }

    /// May this user invite, remove, or change the role of members? An owner or admin — and only
    /// on a list whose roster is Astrid's. On a GitHub board it is GitHub's
    /// (`supports.membership == false`, AITD-491); a server too old to send the key means classic.
    static func canManageMembers(_ list: TaskList, userId: String?) -> Bool {
        canEditSettings(list, userId: userId) && (list.supports?.membership ?? true)
    }

    /// May this user put an agent of their own on the list? Core's `mayAddAgent`: anyone who can edit
    /// it, admin or not (ADEV-1382). Not where the people are GitHub's, nor on a saved filter.
    static func canAddOwnAgent(to list: TaskList, userId: String?) -> Bool {
        guard let userId, list.isVirtual != true, list.supports?.membership ?? true else { return false }
        let request = AddAgentRequest(agent: .init(ownerId: userId), list: AccessFields(list), actorId: userId)
        do {
            return try CoreRules.ask(request, as: AddAgentAnswer.self).allowed
        } catch {
            AppLog.debug("⚠️ [ListPermissions] core mayAddAgent failed: \(error)")
            return false
        }
    }

    private struct AddAgentRequest: Encodable {
        struct Agent: Encodable {
            let id = ""
            let ownerId: String
        }
        let kind = "mayAddAgent"
        let agent: Agent
        let list: AccessFields
        let actorId: String
    }

    private struct AddAgentAnswer: Decodable { let allowed: Bool }

    /// May this user delete the list? The owner only: deleting a shared list destroys other
    /// people's work, so it stays with the owner even though an admin may edit everything else.
    static func canDelete(_ list: TaskList, userId: String?) -> Bool {
        access(list, userId: userId).canDelete
    }

    /// May this user add tasks to the list? Web's `canUserEditTasks`.
    static func canAddTasks(_ list: TaskList, userId: String?) -> Bool {
        projectAccess(list, userId: userId).canEditTasks
    }

    /// Is `task` read-only for this user in `list`? Web's `canUserEditTask`, negated.
    static func isTaskReadOnly(_ task: Task, in list: TaskList, userId: String?) -> Bool {
        !projectAccess(list, userId: userId, task: task).canEditTask
    }

    /// May this user edit or delete `comment` on `task`? astrid-core's `commentAccess` (ADEV-1045):
    /// Edit is the author's alone; Delete is also the task's creator's, its assignee's and anyone's
    /// who manages a list the task is on, as the server allows. Every list counts, read from
    /// `knownLists` first because the task's embedded copy may omit its members. A task this
    /// device does not know still leaves the author their own comment.
    static func commentAccess(_ comment: Comment, on task: Task?, knownLists: [TaskList],
                              userId: String?) -> CommentAccess {
        guard let userId else { return .none }
        let embedded = task?.lists ?? []
        let listIds = Set(task?.listIds ?? []).union(embedded.map(\.id))
        let known = knownLists.filter { listIds.contains($0.id) }
        let knownIds = Set(known.map(\.id))
        let lists = known + embedded.filter { !knownIds.contains($0.id) }
        let request = CommentAccessRequest(
            userId: userId, commentAuthorId: comment.authorId,
            task: .init(creatorId: task?.effectiveCreatorId, assigneeId: task?.assigneeId,
                        lists: lists.map { AccessFields($0) }))
        do {
            return try CoreRules.ask(request, as: CommentAccess.self)
        } catch {
            AppLog.debug("⚠️ [ListPermissions] core commentAccess failed: \(error)")
            return .none
        }
    }

    private struct CommentAccessRequest: Encodable {
        struct OnTask: Encodable {
            let creatorId: String?
            let assigneeId: String?
            let lists: [AccessFields]
        }
        let kind = "commentAccess"
        let userId: String
        let commentAuthorId: String?
        let task: OnTask
    }

    /// The list that decides who may edit `task`: the list being viewed, then the full list this
    /// device knows (it carries the whole roster from getLists), and only then the task's embedded
    /// copy — the tasks endpoint may omit its members (leanListMembers).
    static func governingList(for task: Task, viewing: TaskList?, knownLists: [TaskList]) -> TaskList? {
        viewing
            ?? (task.listIds ?? []).lazy.compactMap { id in knownLists.first { $0.id == id } }.first
            ?? task.lists?.first
    }

    /// Does a task's detail open read-only? One answer for the iPhone list, the iPad panel and
    /// every other detail surface (ADEV-1034: the iPad panel kept its own featured-only copy, so a
    /// user with no edit right on a shared list got an editable panel there and not on iPhone).
    ///
    /// Signed out is read-only. A featured public list is editable only for your own task. My
    /// Tasks, and a task whose list this device does not know, are editable — the server decides.
    /// Otherwise `isTaskReadOnly` on the governing list.
    static func isTaskDetailReadOnly(_ task: Task, viewing: TaskList?, knownLists: [TaskList],
                                     isViewingFromFeatured: Bool, isMyTasks: Bool,
                                     userId: String?) -> Bool {
        guard let userId else { return true }
        if isViewingFromFeatured { return !task.isCreatedBy(userId) }
        if isMyTasks { return false }
        guard let list = governingList(for: task, viewing: viewing, knownLists: knownLists) else {
            return false
        }
        return isTaskReadOnly(task, in: list, userId: userId)
    }
}
