//  PriorityEditor.swift
//  The one priority editor (ADEV-959). Compiled into the iOS and Mac targets: the task details'
//  row, quick add's sheet, the leading control's popover, the list defaults and the Mac's
//  pickers are layouts of this view. They choose a size; none of them draws its own buttons.

import SwiftUI

/// The four priority buttons — ○ ! !! !!! — in the theme's priority colours
/// (`palette.priorityColor(_:)`, ADEV-954). The selected one is filled, the rest outlined.
///
/// A tap is reported for EVERY button, including the one already selected (task a6cd1367: the
/// first tap most often lands on the current priority, and swallowing it read as a dead control).
/// What a tap means — save, dismiss, ignore a no-op — is the owner's call.
struct PriorityEditor: View {
    /// The choices, in the order every surface shows them: none, then low to high. The core has no
    /// priority-picker rule (the four levels are the wire's 0…3), so this is the one Swift list.
    static let options: [Task.Priority] = [.none, .low, .medium, .high]

    /// How big the buttons are and how they sit. Each surface is one of these, not its own view.
    struct Layout: Equatable {
        let buttonWidth: CGFloat
        let buttonHeight: CGFloat
        let fontSize: CGFloat
        let strokeWidth: CGFloat
        let spacing: CGFloat
        /// Quick add's sheet spreads the four across the row; everywhere else they sit together.
        let fillsWidth: Bool
        /// The compact control's closed face is at least this big and grows with its mark.
        var growsWithMark = false

        /// Task details on iOS: 40pt squares.
        static let detail = Layout(buttonWidth: AstridTokens.Space.s40, buttonHeight: AstridTokens.Space.s40,
                                   fontSize: 14, strokeWidth: AstridTokens.Size.Compact.selectionOutline,
                                   spacing: AstridTokens.Space.s12, fillsWidth: false)
        /// Quick add's sheet on iOS: a full-height touch target, spread across the row.
        static let quickAdd = Layout(buttonWidth: AstridTokens.Space.s48,
                                     buttonHeight: AstridTokens.Size.Comfortable.hitTarget,
                                     fontSize: 14, strokeWidth: AstridTokens.Size.Compact.selectionOutline,
                                     spacing: AstridTokens.Space.s12, fillsWidth: true)
        /// The iOS compact control's closed face: only the current priority (Task 42013da7).
        static let detailCompact = Layout(buttonWidth: 30, buttonHeight: 28, fontSize: 14,
                                          strokeWidth: AstridTokens.Size.Compact.selectionOutline,
                                          spacing: AstridTokens.Space.s12, fillsWidth: false,
                                          growsWithMark: true)
        // The Mac's layouts (`.mac`, `.macPopover`) live with its wrapper, MacPriorityPicker.
    }

    let selection: Task.Priority
    var layout: Layout = .detail
    /// Several tasks whose priorities differ (ADEV-1327): no button reads as the current one.
    var isMixed = false
    let onSelect: (Task.Priority) -> Void

    private func isCurrent(_ priority: Task.Priority) -> Bool { !isMixed && selection == priority }

    var body: some View {
        HStack(spacing: layout.spacing) {
            ForEach(Self.options, id: \.self) { priority in
                Button { onSelect(priority) } label: {
                    PriorityFace(priority: priority, filled: isCurrent(priority), layout: layout)
                }
                .buttonStyle(.plain)
                .priorityEditorHover(priority)
                .accessibilityLabel(Text(priority.pickerTitle))
                .accessibilityAddTraits(isCurrent(priority) ? .isSelected : [])
                .frame(maxWidth: layout.fillsWidth ? .infinity : nil)
            }
        }
    }
}

/// One priority's face: its mark in a rounded square of its colour, filled or outlined. The
/// editor's buttons and the compact pickers' "current priority" button both draw this, so the
/// closed control and the open one cannot look like different things.
struct PriorityFace: View {
    let priority: Task.Priority
    let filled: Bool
    var layout: PriorityEditor.Layout = .detail
    @ThemedPalette private var palette

    /// The compact control's face: the current priority, filled unless it is none.
    static func current(_ priority: Task.Priority, layout: PriorityEditor.Layout) -> PriorityFace {
        PriorityFace(priority: priority, filled: priority != .none, layout: layout)
    }

    var body: some View {
        let color = palette.priorityColor(priority)
        Text(PriorityGlyph.symbol(priority))
            .priorityEditorFont(layout.fontSize)
            .frame(width: layout.growsWithMark ? nil : layout.buttonWidth,
                   height: layout.growsWithMark ? nil : layout.buttonHeight)
            .frame(minWidth: layout.growsWithMark ? layout.buttonWidth : nil,
                   minHeight: layout.growsWithMark ? layout.buttonHeight : nil)
            .foregroundColor(filled ? .white : color)
            .background(RoundedRectangle(cornerRadius: Theme.radiusSmall).fill(filled ? color : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall).stroke(color, lineWidth: layout.strokeWidth))
    }
}

private extension View {
    /// The Mac's mark follows View ▸ Bigger (ADEV-406); iOS's is a fixed size, as it always was.
    @ViewBuilder
    func priorityEditorFont(_ size: CGFloat) -> some View {
        #if os(macOS)
        macFont(.system(size: size, weight: .semibold))
        #else
        font(.system(size: size, weight: .semibold))
        #endif
    }

    /// A pointing hand and the priority's name on hover, on the Mac.
    @ViewBuilder
    func priorityEditorHover(_ priority: Task.Priority) -> some View {
        #if os(macOS)
        macPointingHand().help(priority.pickerTitle)
        #else
        self
        #endif
    }
}

extension Task.Priority {
    /// Spoken/menu name — the ! symbols are unreadable in a menu and to VoiceOver.
    var pickerTitle: String {
        switch self {
        case .none:   return NSLocalizedString("priority.none", comment: "")
        case .low:    return NSLocalizedString("priority.low", comment: "")
        case .medium: return NSLocalizedString("priority.medium", comment: "")
        case .high:   return NSLocalizedString("priority.high", comment: "")
        }
    }
}
