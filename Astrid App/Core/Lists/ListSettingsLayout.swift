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

        /// What the editor row named after its section offers.
        func operations(_ section: String) -> [String] {
            sections.first { $0.id == section }?.rows.first { $0.id == section }?.operations ?? []
        }
    }

    struct Section: Decodable, Equatable {
        let id: String
        let titleKey: String?
        var rows: [Row] = []

        private enum CodingKeys: String, CodingKey { case id, titleKey, rows }

        init(id: String, titleKey: String?, rows: [Row] = []) {
            self.id = id
            self.titleKey = titleKey
            self.rows = rows
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            titleKey = try c.decodeIfPresent(String.self, forKey: .titleKey)
            rows = try c.decodeIfPresent([Row].self, forKey: .rows) ?? []
        }
    }

    /// A row of a section. An `editor` row says what the editor must offer (ADEV-540).
    struct Row: Decodable, Equatable {
        let id: String
        let kind: String?
        var operations: [String] = []
        var fields: [String] = []

        private enum CodingKeys: String, CodingKey { case id, kind, operations, fields }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            kind = try c.decodeIfPresent(String.self, forKey: .kind)
            operations = try c.decodeIfPresent([String].self, forKey: .operations) ?? []
            fields = try c.decodeIfPresent([String].self, forKey: .fields) ?? []
        }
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

    /// Whose settings: a list's or a project's (ADEV-1685). Core answers both from one table.
    enum SettingsFor: String, Encodable { case list, project }

    struct Request: Encodable, Equatable {
        let kind = "listSettings"
        var settingsFor = SettingsFor.list
        /// "regular", "status" or "savedFilter".
        let listKind: String
        let inProject: Bool
        let hasBoard: Bool
        let canEditSettings: Bool
        /// Apple draws Filters as a tab; web keeps it in its toolbar.
        let filtersAsTab: Bool
    }

    // MARK: - What is inside Members and AI agent

    /// One block inside a section, the same for a list and a project (core ADEV-1686).
    struct Part: Decodable, Equatable {
        let section: String
        let id: String
        let titleKey: String
    }

    /// The part ids this build draws.
    enum PartId {
        static let sharedAgents = "sharedAgents"
        static let ownAgents = "ownAgents"
    }

    private struct PartsRequest: Encodable {
        let kind = "settingsParts"
        let settingsFor: SettingsFor
        let listKind: String
        let canEditSettings: Bool
        let canEditTasks: Bool
    }

    static func parts(settingsFor: SettingsFor, listKind: String = "regular", canEditSettings: Bool,
                      canEditTasks: Bool) -> [Part] {
        do {
            return try CoreRules.ask(PartsRequest(settingsFor: settingsFor, listKind: listKind,
                                                  canEditSettings: canEditSettings, canEditTasks: canEditTasks),
                                     as: [Part].self)
        } catch {
            AppLog.debug("⚠️ [ListSettingsLayout] core settingsParts failed: \(error)")
            return []
        }
    }

    /// Core's tabs for a project. A core older than the rule still opens on its people.
    static func projectTabs(canEditSettings: Bool) -> [Tab] {
        tabs(for: Request(settingsFor: .project, listKind: "regular", inProject: true, hasBoard: true,
                          canEditSettings: canEditSettings, filtersAsTab: true))
            .filter { $0.id != TabId.filters }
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

    /// The operations core's editor row `section` (whose row shares its id) offers on the
    /// Project & Agents tab — empty when the section is not offered for this list.
    static func operations(for list: TaskList, canEditSettings: Bool, section: String) -> [String] {
        tabs(for: list, canEditSettings: canEditSettings)
            .first { $0.id == TabId.projectAgents }?
            .sections.first { $0.id == section }?
            .rows.first { $0.id == section }?
            .operations ?? []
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
