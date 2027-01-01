import Foundation

/// The "Filtered" line — astrid-core's `filteredLine` rule (core ADEV-1706, CONTRACTS "The
/// "Filtered" line"): which filters are on, in words, and what Clear does. One rule for a list, a
/// project, My Tasks and a saved filter, in list view and on a board. The core answers nothing when
/// no filter is on, so ask for `FilteredLine?`.
public struct FilteredLine: Decodable, Equatable, Sendable {
    /// "Filtered:", drawn bold.
    public let labelKey: String
    /// Every filter that is on, in the sheet's order. The line names the first, or the first two.
    public let filters: [FilterName]
    /// How the names are joined; nil with one filter, whose words are the text.
    public let textKey: String?
    /// How many filters are not named, only with three or more.
    public let moreCount: Int?
    /// The whole sentence for VoiceOver, with the same arguments.
    public let sentenceKey: String
    /// Nil where there is nothing to clear.
    public let clear: ClearFilters?

    /// One filter in words: `titleKey` with `title`, or with `shown` and `total`, as its arguments.
    /// With no `titleKey`, `title` is the words: a board column's own name.
    public struct FilterName: Decodable, Equatable, Sendable {
        public let field: String
        public let titleKey: String?
        public let title: String?
        public let shown: Int?
        public let total: Int?
    }

    public struct ClearFilters: Decodable, Equatable, Sendable {
        public let titleKey: String
        /// What VoiceOver says for the button.
        public let sentenceKey: String
        public let action: ClearAction
    }

    public enum ClearAction: Decodable, Equatable, Sendable {
        /// Write these fields and nothing else, so the sort stays; nil clears a field.
        case changes([String: String?])
        /// Return to the list's default view.
        case returnToDefaultView

        private enum CodingKeys: String, CodingKey { case kind, changes }
        private enum Kind: String, Decodable { case changes, returnToDefaultView }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(Kind.self, forKey: .kind) {
            case .changes: self = .changes(try container.decode([String: String?].self, forKey: .changes))
            case .returnToDefaultView: self = .returnToDefaultView
            }
        }
    }
}
