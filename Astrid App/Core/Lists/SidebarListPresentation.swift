//  SidebarListPresentation.swift
//  What a sidebar list row shows beyond its name, shared by iPhone, iPad and Mac (ADEV-60).
//
//  The design review found the Mac sorting Favorites by name where iOS sorts by the order the
//  person set, and drawing no privacy mark at all. One copy here, so the two cannot drift again.

import AstridCore
import SwiftUI

/// Every sidebar section, as astrid-core's `sidebar` rule draws it (core ADEV-1042, D80;
/// ADEV-1047), for iPhone, iPad and Mac alike: the sections top to bottom, Favorites in the order
/// the person arranged them, Lists A–Z without the public lists the reader does not manage, the two
/// public sections at most two rows each with whether "See all" follows, and My Tasks' badge. The
/// Swift sorts and `prefix(2)` this replaced (ADEV-60, ADEV-1036, dfb037c7) are gone; this only
/// translates — the app's lists go in, the core's ids come back as the same lists.
///
/// The Projects section's rows stay with `SidebarProjects`; its place in the order is from here.
struct SidebarSections: Equatable {
    /// A section, named as the core names the field that holds it.
    enum Kind: String, CaseIterable { case myTasks, favorites, projects, lists, publicSharedLists, publicLists }

    /// One public section: the rows to draw and whether the cap is hiding more.
    struct PublicRows: Equatable {
        let lists: [TaskList]
        let seeAll: Bool
    }

    /// Everything the answer is made of — the key a view memoizes it on.
    struct Inputs: Equatable {
        let lists: [TaskList]
        let publicLists: [TaskList]
        let publicListsEnabled: Bool
        let viewerId: String?
        let myTasksBadge: Int
    }

    let order: [Kind]
    let myTasksBadge: Int
    let favorites: [TaskList]
    let lists: [TaskList]
    let publicSharedLists: PublicRows?
    let publicLists: PublicRows?

    static func make(_ inputs: Inputs) -> SidebarSections {
        // The split into contributable and copy-only is what the server's type says (dfb037c7);
        // nothing public while the `public_lists` flag is off (ADEV-890).
        let offered = PublicListSections.offered(inputs.publicLists, enabled: inputs.publicListsEnabled)
        let shared = PublicListSections.collaborative(offered)
        let suggested = PublicListSections.browsable(offered)
        guard let answer = CoreRules.sidebarSections(
            lists: inputs.lists.map(input), projects: nil, myTasksBadge: inputs.myTasksBadge,
            viewerId: inputs.viewerId, publicSharedLists: shared.map(input), publicLists: suggested.map(input))
        else {
            // No answer from the core: keep every list reachable, in the order it arrived.
            return SidebarSections(order: Kind.allCases, myTasksBadge: inputs.myTasksBadge, favorites: [],
                                   lists: inputs.lists, publicSharedLists: nil, publicLists: nil)
        }
        let byId = Dictionary((inputs.lists + offered).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = { (ids: [String]) in ids.compactMap { byId[$0] } }
        let section = { (answer: SidebarPublicSection?) in
            answer.map { PublicRows(lists: rows($0.listIds), seeAll: $0.seeAll) }
        }
        return SidebarSections(order: answer.order.compactMap(Kind.init(rawValue:)),
                               myTasksBadge: answer.myTasksBadge ?? inputs.myTasksBadge,
                               favorites: rows(answer.favoriteIds), lists: rows(answer.listIds),
                               publicSharedLists: section(answer.publicSharedLists),
                               publicLists: section(answer.publicLists))
    }

    /// A list in the wire shape the rule reads: what makes it a place, a favourite, and the
    /// reader's to manage.
    private static func input(_ list: TaskList) -> SidebarListInput {
        SidebarListInput(
            id: list.id, name: list.name, projectId: list.projectId, listType: list.listType,
            isFavorite: list.isFavorite, favoriteOrder: list.favoriteOrder, isVirtual: list.isVirtual,
            privacy: list.privacy?.rawValue, publicListType: list.publicListType, ownerId: list.ownerId,
            owner: list.owner.map { SidebarListInput.Ref(id: $0.id) },
            listMembers: list.listMembers?.map {
                SidebarListMemberInput(userId: $0.userId, role: $0.role, user: $0.user.map { SidebarListInput.Ref(id: $0.id) })
            })
    }
}

/// The list row's privacy mark: a globe for a public list, two people for a shared one, nothing
/// for a private list.
struct ListPrivacyGlyph: View {
    let privacy: TaskList.Privacy?

    var body: some View {
        switch privacy {
        case .PUBLIC:
            Image(systemName: "globe")
                .font(.caption)
                .foregroundColor(Theme.accent)
        case .SHARED:
            Image(systemName: "person.2.fill")
                .font(.caption)
                .foregroundColor(Theme.success)
        case .PRIVATE, .none:
            EmptyView()
        }
    }
}
