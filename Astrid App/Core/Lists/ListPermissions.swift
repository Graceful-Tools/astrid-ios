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
        CoreRules.listAccess(of: AccessFields(list, userId: userId), userId: userId,
                             taskCreatorId: task?.effectiveCreatorId)
    }

    /// The id a list carries from the moment this device makes it until the server answers the
    /// create with the real one.
    private static let pendingCreateIdPrefix = "temp_"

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

        /// ADEV-881: the core caches a list this device made with no owner, and the server names
        /// the maker as owner when the create lands. Signed out (local-only) it never lands, so the
        /// maker could not add a task to their own list. Until the server answers, the owner is
        /// what it will record: the person on this device. A list with a real id is the server's
        /// answer and is left alone.
        init(_ list: TaskList, userId: String?) {
            let pendingCreate = list.id.hasPrefix(ListPermissions.pendingCreateIdPrefix)
            ownerId = list.ownerId ?? (pendingCreate ? userId : nil)
            owner = list.owner.map { Ref(id: $0.id) }
            privacy = list.privacy?.rawValue
            publicListType = list.publicListType
            listMembers = (list.listMembers ?? []).map {
                Member(userId: $0.userId, role: $0.role, user: $0.user.map { Ref(id: $0.id) })
            }
        }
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
}
