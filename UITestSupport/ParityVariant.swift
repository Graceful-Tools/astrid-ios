//  ParityVariant.swift
//  The variants `npm run parity:check` captures each screen in, for both UI suites (ADEV-1018).

import Foundation

/// One theme and one way of holding the device: `ocean`, `light` or `dark`, `-landscape` to turn
/// it (iPhone and iPad only). Every client defaults to ocean and keeps its own theme setting,
/// ignoring the system's appearance (the first dark run came out ocean on both sides), so each
/// side is handed the theme: the app its `themeMode` default, the web its `astrid-theme` storage.
/// `scripts/parity-check.sh` names them in `TEST_RUNNER_PARITY_VARIANTS`, which reaches the
/// runner as `PARITY_VARIANTS`; with none, ocean portrait only.
struct ParityVariant {
    let theme: String
    let landscape: Bool

    static let themes = ["ocean", "light", "dark"]
    static let standard = ParityVariant(theme: "ocean", landscape: false)

    /// The variants this run was asked for.
    static var requested: [ParityVariant] { parse(ProcessInfo.processInfo.environment["PARITY_VARIANTS"]) }

    /// The capture's screen name: `list` in ocean portrait, else `list-dark`,
    /// `list-landscape`, `list-dark-landscape`, so each variant is its own pair.
    func screen(_ base: String) -> String {
        base + (theme == "ocean" ? "" : "-\(theme)") + (landscape ? "-landscape" : "")
    }

    static func parse(_ list: String?) -> [ParityVariant] {
        let names = (list ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let variants = names.compactMap { name -> ParityVariant? in
            let landscape = name.hasSuffix("-landscape")
            let theme = landscape ? String(name.dropLast("-landscape".count)) : name
            return themes.contains(theme) ? ParityVariant(theme: theme, landscape: landscape) : nil
        }
        return variants.isEmpty ? [standard] : variants
    }
}
