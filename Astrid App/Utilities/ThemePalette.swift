import SwiftUI

// One palette per theme (register DS8, AITD-611).
//
// iOS used to read fixed light values from `Theme` and pick the dark one with a
// `colorScheme == .dark ? Theme.Dark.x : Theme.x` ternary at each use — about 625 of them. A
// ternary has two arms, so Ocean always rendered with light's text and borders, and core's Ocean
// contrast fix (DS1) never reached iOS. The Mac resolves a whole `AstridTokens.Palette` from the
// selected theme instead; this is the same resolution for iOS, done once per view.
//
// In a view:
//
//     @ThemedPalette private var palette
//     ...
//     .foregroundColor(palette.textPrimary)
//
// Views move over one at a time; each move lowers the `darkSchemeTernaries` design budget.

extension AstridTokens {
    /// The palette for a theme. `auto` follows the system appearance; every other mode is fixed,
    /// whatever the system says.
    static func palette(for mode: ThemeMode, colorScheme: ColorScheme) -> Palette {
        switch mode.resolved(for: colorScheme) {
        case .ocean: return ocean
        case .dark:  return dark
        case .light, .auto: return light
        }
    }
}

extension AstridTokens.Palette {
    /// A priority's colour in this theme (ADEV-954): the ring round a face, the U, the repeat
    /// arrows, the picker's buttons. One answer for both apps; it used to be a switch per view,
    /// each reading Light's static `Theme.priority*`. The checkbox alone draws "no priority" in
    /// muted text instead (`TaskCheckboxAsset.tint`, as on web).
    func priorityColor(_ priority: Task.Priority) -> Color {
        switch priority {
        case .none: return priorityNone
        case .low: return priorityLow
        case .medium: return priorityMedium
        case .high: return priorityHigh
        }
    }
}

/// The current theme's palette, read from the same `themeMode` setting and system appearance
/// the rest of the app uses. A dynamic property, so a theme change re-renders the view.
@propertyWrapper
struct ThemedPalette: DynamicProperty {
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @Environment(\.colorScheme) private var colorScheme

    init() {}

    var wrappedValue: AstridTokens.Palette {
        AstridTokens.palette(for: themeMode, colorScheme: colorScheme)
    }
}
