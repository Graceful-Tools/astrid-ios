//  ProjectQuickAddList.swift
//  Which list a project's quick add puts a new task in, and which lists its picker offers
//  (ADEV-927). The picker sits inside the quick-add defaults sheet (iOS) and popover (Mac), with
//  Priority and Who; it starts on the project's default list, the core's choice
//  (`ProjectViewRule.newTaskListId`). There is still no "Adding to" menu over the composer
//  (ADEV-900, ADEV-876).

import Foundation

enum ProjectQuickAddList {
    /// The lists the picker offers: the project's rows (as Project settings lists them), in that
    /// order, that the viewer can see. A virtual list is never a place a task can be added.
    static func choices(rowIds: [String], lists: [TaskList]) -> [TaskList] {
        let byId = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rowIds.compactMap { byId[$0] }.filter { $0.isVirtual != true }
    }

    /// One list is no choice: the picker is drawn only when there are two or more.
    static func offersPicker(_ choices: [TaskList]) -> Bool { choices.count > 1 }

    /// The list a new task joins: the one picked while it is still one of the choices, else
    /// `fallback`, the project's default list.
    static func target(picked: String?, choices: [TaskList], fallback: TaskList?) -> TaskList? {
        if let picked, let list = choices.first(where: { $0.id == picked }) { return list }
        return fallback
    }
}

/// The quick-add sheet's rows, in the order Jon named them (ADEV-927 follow-up): List, Who,
/// Priority. Each is drawn as the task details draw it, its mark on the left and the choices to its
/// right (`TwoColumnRow`), so the sheet reads like the details it fills in.
enum QuickAddSheetRows {
    /// How much of the screen the sheet opens to on iPhone and iPad: taller than the half it used
    /// to take (ADEV-927 follow-up), and it still pulls up to full height.
    static let openHeightFraction = 0.75

    enum Row: Equatable {
        case list, who, priority

        var mark: TaskFieldMark {
            switch self {
            case .list: return .lists
            case .who: return .who
            case .priority: return .priority
            }
        }
    }

    static func rows(offersList: Bool, offersWho: Bool, offersPriority: Bool) -> [Row] {
        [offersList ? Row.list : nil, offersWho ? .who : nil, offersPriority ? .priority : nil]
            .compactMap { $0 }
    }
}
