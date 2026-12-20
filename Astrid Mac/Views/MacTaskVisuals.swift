//  MacTaskVisuals.swift
//  Astrid for Mac — shared task visual language mirroring iOS (Task: Mac UI mapping):
//  priority symbols/colors, the completion checkbox, and the 4-button priority picker. Pure
//  mappings are testable; the checkbox is the shared `TaskCheckboxArt` (ADEV-164), the priority
//  buttons the shared `PriorityEditor` (ADEV-959).

#if os(macOS)
import SwiftUI

enum MacTaskVisuals {
    /// Checkbox sizes. 20/22 read chunky next to macOS's 13pt body text — the box should sit with
    /// the type, not dominate the row.
    static let rowCheckboxSize = AstridTokens.Size.Compact.leadingControl   // 17 (AITD-610: core tokens)
    static let detailCheckboxSize = AstridTokens.Size.Compact.leadingControlDetail   // 19

    /// The row's leading control at the app's text size (ADEV-406). It grows with View ▸ Bigger,
    /// as web's grows with browser zoom: a fixed 17pt box beside a 200% title reads as a dot.
    /// Rows read `@Environment(\.macTextScale)` and pass it here; 100% is `rowCheckboxSize` exactly.
    static func rowCheckboxSize(scale: CGFloat) -> CGFloat { rowCheckboxSize * scale }

    /// Priority glyphs, matching iOS PriorityButton (○ / ! / !! / !!!).
    /// Deferred to the shared glyphs (task c8a1ff51). The "!"/"!!"/"!!!" convention was written
    /// out in half a dozen places, and a convention spelled six times is one that drifts.
    static func prioritySymbol(_ p: Task.Priority) -> String { PriorityGlyph.symbol(p) }

    static func priorityLabel(_ p: Task.Priority) -> String {
        switch p {
        case .none: return NSLocalizedString("priority.none", comment: "")
        case .low: return NSLocalizedString("priority.low", comment: "")
        case .medium: return NSLocalizedString("priority.medium", comment: "")
        case .high: return NSLocalizedString("priority.high", comment: "")
        }
    }

    /// The selected theme's priority colour: the palette's one answer, shared with iOS (ADEV-954).
    /// It read Light's static `Theme.priority*`, so Dark drew Light's low priority.
    static func priorityColor(_ p: Task.Priority) -> Color { Theme.palette.priorityColor(p) }

    /// The shared editor's choices (ADEV-959).
    static let allPriorities: [Task.Priority] = PriorityEditor.options
}

/// Completion checkbox: the shared art iOS and web draw, from astrid-core's layers (ADEV-164).
struct MacTaskCheckbox: View {
    let completed: Bool
    let priority: Task.Priority
    var size: CGFloat = 20
    /// Repeating tasks get the arrow-cornered box iOS and web show (ca13c94b).
    var repeating: Bool = false

    var body: some View {
        TaskCheckboxArt(priority: priority.rawValue, completed: completed, repeating: repeating, size: size)
            // Spring, not a linear fade: the check should pop in when the row DOES stay in place.
            .animation(MacMotion.spring, value: completed)
            .accessibilityLabel(completed ? NSLocalizedString("tasks.completed", comment: "") : NSLocalizedString("mac.not_completed", comment: ""))
    }
}

/// What one tap on a priority button produces. Extracted from the view so the rule that
/// matters — a tap is a selection even when it picks the priority already set — is
/// testable without a UI harness (task a6cd1367).
enum MacPriorityTap {
    /// A tap always resolves to the priority tapped, and always counts as a selection.
    /// Observing a value CHANGE instead is what swallowed the tap that landed on the
    /// task's current priority, which is most often the first one.
    static func outcome(tapped: Task.Priority,
                        current: Task.Priority) -> (selection: Task.Priority, notify: Bool) {
        (selection: tapped, notify: true)
    }
}

extension PriorityEditor.Layout {
    /// The Mac: desktop-compact rounded squares (0c1c83d4), inline in a row.
    static let mac = PriorityEditor.Layout(buttonWidth: 22, buttonHeight: 22, fontSize: 11,
                                           strokeWidth: 1.2, spacing: 6, fillsWidth: false)
    /// The Mac's popover: the same buttons, a little more room between them.
    static let macPopover = PriorityEditor.Layout(buttonWidth: mac.buttonWidth, buttonHeight: mac.buttonHeight,
                                                  fontSize: mac.fontSize, strokeWidth: mac.strokeWidth,
                                                  spacing: AstridTokens.Space.s8, fillsWidth: false)
}

/// The Mac's priority picker: the shared `PriorityEditor` (ADEV-959) at desktop-compact size
/// (0c1c83d4), inline or in the Mac's own popover. It wraps the editor; it does not redraw it.
struct MacPriorityPicker: View {
    @Binding var selection: Task.Priority
    /// Shows ONLY the selected priority; click to change (Task 42013da7). Four buttons spend a
    /// row displaying three options the task is not set to.
    var compact: Bool = false
    /// Called for EVERY tap, including one on the priority already selected. Owners that
    /// need to save or dismiss must use this rather than watching `selection` change —
    /// see `MacPriorityTap`.
    var onSelect: ((Task.Priority) -> Void)? = nil

    @State private var showingPicker = false

    // Rounded SQUARES, like iOS. 28×22 read as a wide rectangle — a different control
    // from the phone's. 22 stays inside the desktop-compact bounds (0c1c83d4), so
    // squaring them doesn't reopen that decision.
    static let buttonWidth: CGFloat = PriorityEditor.Layout.mac.buttonWidth
    static let buttonHeight: CGFloat = PriorityEditor.Layout.mac.buttonHeight

    var body: some View {
        if compact {
            // A POPOVER of the real buttons, not a Menu — the same conclusion iOS reached.
            // AppKit draws menu items in the system's own style, so the priority COLOURS, which
            // are the entire point of this control, never appeared: the menu showed four lines
            // of identical grey text. The popover shows the same coloured buttons the
            // full-width picker has always had.
            Button { showingPicker = true } label: {
                PriorityFace.current(selection, layout: .mac)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .macPointingHand()
            .help(MacTaskVisuals.priorityLabel(selection))
            .accessibilityLabel(Text(MacTaskVisuals.priorityLabel(selection)))
            .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
                PriorityEditor(selection: selection, layout: .macPopover) { p in
                    showingPicker = false
                    tap(p)
                }
                .padding(Theme.spacing12)
            }
        } else {
            PriorityEditor(selection: selection, layout: .mac) { tap($0) }
        }
    }

    /// The single place a tap is turned into a selection, so the inline row and the
    /// compact popover cannot disagree about what a tap means.
    private func tap(_ p: Task.Priority) {
        let outcome = MacPriorityTap.outcome(tapped: p, current: selection)
        selection = outcome.selection
        guard outcome.notify, let onSelect else { return }
        // Defer callback one runloop turn so owner writes don't publish during this control's
        // own update pass ("Publishing changes from within view updates…").
        DispatchQueue.main.async {
            onSelect(outcome.selection)
        }
    }
}
#endif
