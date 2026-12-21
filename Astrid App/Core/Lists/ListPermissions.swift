import AstridCore
import Foundation

/// Who may do what with a list (Task da56d096) — answered by astrid-core.
///
/// Permission decisions are a cross-platform contract with Web (see astrid-web
/// `docs/PRODUCT_CONTRACT.md`): astrid-core's `permissions` runs web's own rules, locked by the
/// contract fixture generated from `lib/list-permissions.ts`. This type is the Swift face of that
/// answer and holds no rule of its own. The Swift copy it replaced matched roles case-sensitively
/// and only on `userId`, so members written as `MEMBER` by an old endpoint were locked out on Apple
/// only (astrid-core `docs/CONTRACTS.md` D6).
enum ListPermissions {

    /// Everything `userId` may do with `list`, and with `task` in it when one is given.
    static func access(_ list: TaskList, userId: String?, task: Task? = nil) -> ListAccess {
        CoreRules.listAccess(of: AccessFields(list), userId: userId,
                             taskCreatorId: task?.effectiveCreatorId)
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

        /// A list this device made names its maker as owner in the core's cache before the server
        /// answers (ADEV-881, ADEV-903), so nothing is filled in here.
        init(_ list: TaskList) {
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
    /// A passer-by on a public list has no role here (ADEV-955).
    static func canOpenSettings(_ list: TaskList, userId: String?) -> Bool {
        access(list, userId: userId).hasExplicitRole
    }

    /// May this user change the list's settings — name, image, defaults, filters, sharing?
    /// Owner or admin.
    static func canEditSettings(_ list: TaskList, userId: String?) -> Bool {
        access(list, userId: userId).canManage
    }

    /// May this user invite, remove, or change the role of members? An owner or admin — and only
    /// on a list whose roster is Astrid's. On a GitHub board it is GitHub's
    /// (`supports.membership == false`, AITD-491); a server too old to send the key means classic.
    static func canManageMembers(_ list: TaskList, userId: String?) -> Bool {
        canEditSettings(list, userId: userId) && (list.supports?.membership ?? true)
    }

    /// May this user delete the list? The owner only: deleting a shared list destroys other
    /// people's work, so it stays with the owner even though an admin may edit everything else.
    static func canDelete(_ list: TaskList, userId: String?) -> Bool {
        access(list, userId: userId).canDelete
    }

    /// May this user add tasks to the list? Web's `canUserEditTasks`.
    static func canAddTasks(_ list: TaskList, userId: String?) -> Bool {
        access(list, userId: userId).canEditTasks
    }

    /// Is `task` read-only for this user in `list`? Web's `canUserEditTask`, negated.
    static func isTaskReadOnly(_ task: Task, in list: TaskList, userId: String?) -> Bool {
        !access(list, userId: userId, task: task).canEditTask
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
