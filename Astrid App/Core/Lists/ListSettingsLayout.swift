//  ListSettingsLayout.swift
//  List Settings' tabs and sections, as astrid-core's `listSettings` rule decides them (core
//  ADEV-528, `astrid_rules::rows::list_settings`; Apple ADEV-529).
//
//  Jon, 2026-12-02: list settings differed between iOS and web. The order lives in core now and
//  each client draws it natively, so iOS and the Mac ask here rather than hand-ordering tabs.
//  Core returns keys and kinds, never English; the keys are in Localizable.strings.

import AstridCore
import Foundation

enum ListSettingsLayout {

    /// A tab, in core's order. An id this build does not know is dropped when drawing.
    struct Tab: Decodable, Equatable, Identifiable {
        let id: String
        let titleKey: String?
        let sections: [Section]

        var sectionIds: [String] { sections.map(\.id) }
        func has(_ section: String) -> Bool { sections.contains { $0.id == section } }
    }

    struct Section: Decodable, Equatable {
        let id: String
        let titleKey: String?
    }

    /// The tab ids this build draws.
    enum TabId {
        static let filters = "filters"
        /// Core's "members" tab (named so it is never mistaken for the legacy `.members` roster).
        static let membership = "members"
        static let insights = "insights"
        static let admin = "admin"
        static let projectAgents = "projectAgents"
    }

    struct Request: Encodable, Equatable {
        let kind = "listSettings"
        /// "regular", "status" or "savedFilter".
        let listKind: String
        let inProject: Bool
        let hasBoard: Bool
        let canEditSettings: Bool
        /// Apple draws Filters as a tab; web keeps it in its toolbar.
        let filtersAsTab: Bool
    }

    private struct Answer: Decodable { let tabs: [Tab] }

    /// The question for `list`. A list's board is its project's (creating a board creates the
    /// project), so `hasBoard` follows `inProject`.
    static func request(for list: TaskList, canEditSettings: Bool) -> Request {
        let listKind: String
        if list.isVirtual == true {
            listKind = "savedFilter"
        } else if list.listType == "status" {
            listKind = "status"
        } else {
            listKind = "regular"
        }
        let inProject = list.projectId != nil
        return Request(listKind: listKind, inProject: inProject, hasBoard: inProject,
                       canEditSettings: canEditSettings, filtersAsTab: true)
    }

    /// Core's tabs for `list`. Should the core refuse (a binary older than the rule), the tabs a
    /// reader always had — Filters and Members — so settings never opens empty.
    static func tabs(for list: TaskList, canEditSettings: Bool) -> [Tab] {
        tabs(for: request(for: list, canEditSettings: canEditSettings))
    }

    static func tabs(for request: Request) -> [Tab] {
        do {
            return try CoreRules.ask(request, as: Answer.self).tabs
        } catch {
            AppLog.debug("⚠️ [ListSettingsLayout] core listSettings failed: \(error)")
            return [
                Tab(id: TabId.filters, titleKey: "list_settings.tab.filters", sections: []),
                Tab(id: TabId.membership, titleKey: "list_settings.tab.members", sections: []),
            ]
        }
    }
}
