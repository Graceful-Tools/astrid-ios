import Foundation

/// The view options a picker offers that no list stores — astrid-core's `viewOptions` rule
/// (core#281, ADEV-1043): the board's Done-since periods in menu order, the one ticked, the week
/// they count in and, given the person's local day, the day each preset reaches back to.
///
/// Synchronous and pure, so a menu can ask from a view body as it draws.

/// One row of the Done-since menu.
public struct DoneSincePick: Decodable, Equatable, Sendable {
    /// `today`, `this_week`, `this_month`, `this_year`, `date` (the shell collects the day) or
    /// `all_time`.
    public let kind: String
    public let titleKey: String
    public let isSelected: Bool
    /// The local day the period reaches back to, `YYYY-MM-DD`, for a preset when `today` was given.
    public let start: String?

    public init(kind: String, titleKey: String, isSelected: Bool, start: String? = nil) {
        self.kind = kind
        self.titleKey = titleKey
        self.isSelected = isSelected
        self.start = start
    }
}

/// What the `viewOptions` rule answers.
public struct ViewOptions: Decodable, Equatable, Sendable {
    /// `0` Sunday … `6` Saturday.
    public let weekStart: Int
    public let menuTitleKey: String
    public let doneSince: [DoneSincePick]

    public init(weekStart: Int, menuTitleKey: String, doneSince: [DoneSincePick]) {
        self.weekStart = weekStart
        self.menuTitleKey = menuTitleKey
        self.doneSince = doneSince
    }
}

extension CoreRules {
    /// The Done-since menu with `doneSince` ticked (`nil`: the default) and, when `today` is the
    /// person's local `YYYY-MM-DD`, each preset's start.
    public static func viewOptions(doneSince: String? = nil, today: String? = nil) throws -> ViewOptions {
        try ask(ViewOptionsRequest(doneSince: doneSince, today: today), as: ViewOptions.self)
    }
}

private struct ViewOptionsRequest: Encodable {
    let kind = "viewOptions"
    let doneSince: String?
    let today: String?
}
