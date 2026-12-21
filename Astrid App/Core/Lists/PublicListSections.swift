import Foundation

/// How public lists are grouped in a sidebar (Task dfb037c7).
///
/// Two sections, and the split decides what someone is offered:
///
///   - **Public & Shared** — collaborative lists, which you can contribute to.
///   - **Public Lists** — copy-only, which you may read and copy but not write.
///
/// Getting it backwards either offers a write affordance on a list the server will refuse, or
/// buries a collaborative list among the read-only ones. iOS had this inline; a Mac copy would
/// have been the second place deciding what "collaborative" means, so it lives here instead.
enum PublicListSections {

    /// The one type that means "you can contribute". Anything else — including nil, and including
    /// a type from a newer server — is browse-only, because that is the safe direction to guess.
    static let collaborativeType = "collaborative"

    /// The public lists a sidebar may offer at all: none while the server's `public_lists` flag is
    /// off (ADEV-890, web ADEV-884).
    static func offered(_ lists: [TaskList], enabled: Bool) -> [TaskList] {
        enabled ? lists : []
    }

    /// One list at a time — what the public list browser asks per row to choose between
    /// "View & Add" and "Copy" (ADEV-1038). The sections below are this, filtered.
    static func isCollaborative(_ list: TaskList) -> Bool {
        list.publicListType == collaborativeType
    }

    static func collaborative(_ lists: [TaskList]) -> [TaskList] {
        lists.filter(isCollaborative)
    }

    static func browsable(_ lists: [TaskList]) -> [TaskList] {
        lists.filter { !isCollaborative($0) }
    }

    // How many rows a sidebar section shows, and whether "See all" follows, are astrid-core's
    // `sidebar` answer (ADEV-1047) — `SidebarSections`, not a cap kept here.
}
