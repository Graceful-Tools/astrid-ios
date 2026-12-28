//  MacAssigneeOptions.swift
//  The people the Mac task detail's Who picker can offer.
//
//  The picker was a plain `Picker` over `Text(m.user?.displayName ?? m.userId)`, which drew no
//  avatar at all and, when a member record had not hydrated, put a raw UUID on screen as if it
//  were somebody's name. Deciding WHO is on the list — and making sure each of them arrives
//  with a User an avatar can be built from — is ordinary logic, so it lives here with tests
//  rather than inline in the view.

#if os(macOS)
import Foundation

/// A row of the Who editor: the shared `AssigneeRow` that iOS draws too (ADEV-959). Its label for
/// "no one" is `assignee.unassigned`, the word iOS and web use (task 6c891bce): the Mac once said
/// "No one", untranslated in all twelve languages.
typealias MacAssigneeOption = AssigneeRow

enum MacAssigneeOptions {

    /// What the Mac's pickers ask about `task`: its lists, the agents every picker offers
    /// (`AssignableAgents`, ADEV-1123), and who is signed in.
    ///
    /// WHO and IN WHAT ORDER is astrid-core's `assigneeOptions` (AITD-461, CONTRACTS D47) — the
    /// rule iOS's picker reads, so the Mac follows iOS: no one, then agents, then you, then
    /// everyone by name; a member whose record never hydrated is not offered.
    @MainActor
    static func question(for task: Task) -> AssigneeQuestion {
        let listIds = taskListMembershipIdsInOrder(task)
        return AssigneeQuestion(listIds: listIds,
                                agents: AssignableAgents.shared.offered(on: listIds),
                                currentUser: AuthManager.shared.currentUser)
    }

    /// The picker's rows from the core's answer: only the SHAPING is the Mac's — the "no one"
    /// row first, `isCurrentUser`, and a `User` every face can be drawn from.
    static func rows(_ answer: AssigneeAnswer?, currentUserId: String?) -> [MacAssigneeOption] {
        AssigneeRow.rows(answer, currentUserId: currentUserId)
    }

    /// The composers' Who menu, from the same answer; `members` only for the moment before the
    /// core has given one. The add bar and the ⌥Space window built this separately.
    static func choices(_ answer: AssigneeAnswer?, members: [ListMember]) -> [MacAssigneeChoice] {
        guard answer != nil else {
            return members.map { MacAssigneeChoice(id: $0.userId, label: $0.user?.displayName ?? $0.userId) }
        }
        return rows(answer, currentUserId: nil).compactMap { row in
            row.userId.map {
                MacAssigneeChoice(id: $0, label: row.displayName, isAssignable: row.isAssignable,
                                  whyNot: row.whyNot)
            }
        }
    }
}
#endif
