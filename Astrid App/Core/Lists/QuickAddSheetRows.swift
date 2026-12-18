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
