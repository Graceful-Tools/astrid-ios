//  QuickAddSheetRows.swift
//  The layout of the quick-add defaults sheet (iOS) and popover (Mac). In a project its List row
//  is the core's answer (`ProjectViewRule.newTask`, ADEV-933): which lists it offers, whether it
//  is drawn, and the list the task joins. There is still no "Adding to" menu over the composer
//  (ADEV-900, ADEV-876).

import Foundation

/// The quick-add sheet's rows, in the order Jon named them (ADEV-927 follow-up): List, Who,
/// Priority. Each is drawn as the task details draw it, its mark on the left and the choices to its
/// right (`TwoColumnRow`), so the sheet reads like the details it fills in.
enum QuickAddSheetRows {
    /// How much of the screen the sheet opens to on iPhone and iPad: taller than the half it used
    /// to take (ADEV-927 follow-up), and it still pulls up to full height. Core's
    /// `state.quick-add-sheet-detent` (ADEV-1015), so web's sheet opens to the same height.
    static let openHeightFraction = AstridTokens.State.quickAddSheetDetent

    enum Row: Equatable {
        case list, who, priority, due

        var mark: TaskFieldMark {
            switch self {
            case .list: return .lists
            case .who: return .who
            case .priority: return .priority
            case .due: return .when
            }
        }
    }

    /// The rows in the core composer's order (`ComposerRule.RowId`): List, Who, Priority, Due.
    /// The Due row is the core's to offer (ADEV-962); it puts one on every surface.
    static func rows(offersList: Bool, offersWho: Bool, offersPriority: Bool,
                     offersDue: Bool = false) -> [Row] {
        [offersList ? Row.list : nil, offersWho ? .who : nil, offersPriority ? .priority : nil,
         offersDue ? .due : nil]
            .compactMap { $0 }
    }
}
