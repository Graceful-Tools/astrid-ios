import Foundation

/// The share extension's composer (ADEV-962): core's `share` composer, as the app last read it.
///
/// The extension links neither AstridCore nor the app's `Core/`, so it cannot ask the core
/// itself. The app asks (`ComposerRule.shareComposer`) and leaves the answer in the App Group
/// (`ShareDataManager.saveComposer`); the extension draws exactly the rows it names, in order.
/// Nothing here decides anything: the rows, the lists on offer and the default are the core's.
struct SharedComposer: Codable, Equatable {
    /// One list the share may file into, in the core's order.
    struct ListChoice: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let color: String
    }

    /// The options sheet's rows, in order, as the core's ids (`list`, `priority`, `due`).
    let rows: [String]
    /// The List row's choices; empty when the core offers no List row.
    let lists: [ListChoice]
    /// The list a share files into when the person picks none; nil is My Tasks.
    let defaultListId: String?

    func offers(_ row: String) -> Bool { rows.contains(row) }

    /// The List row is drawn only when the core offers it and there is a list to choose.
    var offersListPick: Bool { offers("list") && !lists.isEmpty }
}
