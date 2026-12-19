//  SidebarSectionCollapse.swift
//  Hide or show the sidebar's "Public Shared Lists" and "Public Lists" sections (ADEV-890), the
//  shared design in astrid-core CONTRACTS.md D79 (ADEV-885) — iPhone, iPad and Mac — and, the same
//  way, Favorites and Lists (ADEV-940).
//
//  Same control as a project section (`SidebarProjectCollapse`): shown until hidden, remembered on
//  this device only, one flag per section under `astrid.sidebarSectionHidden.<section>`. Only
//  "hidden" is stored; showing clears the flag.

import Combine
import Foundation

@MainActor
final class SidebarSectionCollapse: ObservableObject {
    static let shared = SidebarSectionCollapse()

    enum Section: String, CaseIterable {
        case publicSharedLists
        case publicLists
        // Favorites and your own lists hide and show the same way (ADEV-940, reopened).
        case favorites
        case lists

        var titleKey: String {
            switch self {
            case .publicSharedLists: "navigation.public_shared_lists"
            case .publicLists: "navigation.public_lists"
            case .favorites: "navigation.favorites"
            case .lists: "navigation.lists"
            }
        }

        var title: String { NSLocalizedString(titleKey, comment: "") }
        var defaultsKey: String { "astrid.sidebarSectionHidden.\(rawValue)" }
    }

    @Published private(set) var hidden: Set<Section>
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hidden = Set(Section.allCases.filter { defaults.bool(forKey: $0.defaultsKey) })
    }

    func isHidden(_ section: Section) -> Bool {
        hidden.contains(section)
    }

    func toggle(_ section: Section) {
        if hidden.remove(section) == nil {
            hidden.insert(section)
            defaults.set(true, forKey: section.defaultsKey)
        } else {
            defaults.removeObject(forKey: section.defaultsKey)
        }
    }

    /// The rows (and so the See-all link) a section draws: none while it is hidden.
    func visibleRows<Item>(_ rows: [Item], in section: Section) -> [Item] {
        isHidden(section) ? [] : rows
    }

    /// "Show {section}" while hidden, "Hide {section}" while shown (D79 §6).
    func toggleLabel(for section: Section) -> String {
        let key = isHidden(section) ? "sidebar.section.show" : "sidebar.section.hide"
        return String(format: NSLocalizedString(key, comment: ""), section.title)
    }

    /// The toggle's accessibility value: expanded or collapsed.
    func toggleValue(for section: Section) -> String {
        NSLocalizedString(isHidden(section) ? "sidebar.section.collapsed" : "sidebar.section.expanded",
                          comment: "")
    }
}
