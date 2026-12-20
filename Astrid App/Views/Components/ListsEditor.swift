//  ListsEditor.swift
//  The one lists editor (ADEV-959). Compiled into the iOS and Mac targets: iOS task details'
//  `InlineListsPicker` and the Mac's `MacListPicker` popover are layouts of this view. They own
//  what is around it (search, Cancel/Close, chips, the popover); neither draws its own rows.

import SwiftUI

/// The checklist of lists a task can be filed in, in the order the caller got from the core
/// (`ListPicks`, CONTRACTS D28/D50), with "No lists found" when there are none. Membership is
/// multi-select and may be empty, so a tap toggles one list and the editor stays open.
struct ListsEditor: View {
    /// How the rows look on one surface. Each surface is one of these, not its own view.
    struct Layout: Equatable {
        enum Mark: Equatable {
            /// iOS: a circle that fills with a check, on a filled row.
            case circle
            /// Mac: a checkmark on a tinted row, nothing when off.
            case check
        }

        let iconSize: CGFloat
        let rowSpacing: CGFloat
        /// Between the icon, the name and the mark; nil is the stack's default.
        let iconSpacing: CGFloat?
        let rowHorizontalPadding: CGFloat
        let rowVerticalPadding: CGFloat
        let cornerRadius: CGFloat
        let maxHeight: CGFloat
        let mark: Mark
        /// The Mac's row text size (it follows View ▸ Bigger); iOS uses the body style.
        var fontSize: CGFloat = 0
        /// The Mac's checkmark size.
        var markSize: CGFloat = 0
        /// How strongly a chosen row is tinted with the accent (`.check` only).
        var chosenTint: Double = 0
        let emptyStatePadding: EdgeInsets
        let centersEmptyState: Bool

        /// Task details on iOS: what `ListSelectionRow` drew.
        static let detail = Layout(iconSize: 12, rowSpacing: Theme.spacing4, iconSpacing: nil,
                                   rowHorizontalPadding: Theme.spacing12, rowVerticalPadding: Theme.spacing8,
                                   cornerRadius: Theme.radiusSmall, maxHeight: 300, mark: .circle,
                                   emptyStatePadding: EdgeInsets(top: Theme.spacing24, leading: 0,
                                                                 bottom: Theme.spacing24, trailing: 0),
                                   centersEmptyState: true)
        // The Mac's layout (`.mac`) lives with its wrapper, MacListPicker.
    }

    let lists: [TaskList]
    let selectedIds: Set<String>
    var layout: Layout = .detail
    let onToggle: (String) -> Void

    @ThemedPalette private var palette

    /// Membership after a tap on `id`: on when it was off, off when it was on.
    static func toggled(_ selection: Set<String>, _ id: String) -> Set<String> {
        var next = selection
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        return next
    }

    /// The chosen lists in the lists' own (sidebar) order, whatever order they were picked in.
    /// An id with no list is dropped. Both apps' chips and badges draw this.
    static func chosen(_ ids: some Collection<String>, in lists: [TaskList]) -> [TaskList] {
        let wanted = Set(ids)
        return lists.filter { wanted.contains($0.id) }
    }

    var body: some View {
        if lists.isEmpty {
            Text(NSLocalizedString("picker.no_lists", comment: "No lists found"))
                .listsEditorFont(layout.fontSize)
                .foregroundColor(palette.textMuted)
                .frame(maxWidth: layout.centersEmptyState ? .infinity : nil)
                .padding(layout.emptyStatePadding)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: layout.rowSpacing) {
                    ForEach(lists) { list in
                        row(list, isOn: selectedIds.contains(list.id))
                    }
                }
            }
            .frame(maxHeight: layout.maxHeight)
        }
    }

    private func row(_ list: TaskList, isOn: Bool) -> some View {
        Button { onToggle(list.id) } label: {
            HStack(spacing: layout.iconSpacing) {
                ListsEditorIcon(list: list, size: layout.iconSize)
                Text(list.name)
                    .listsEditorFont(layout.fontSize)
                    .foregroundColor(palette.textPrimary)
                // iOS kept the stack's default gap before the mark; the Mac's row had none.
                Spacer(minLength: layout.iconSpacing == nil ? nil : 0)
                mark(isOn)
            }
            .padding(.horizontal, layout.rowHorizontalPadding)
            .padding(.vertical, layout.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: layout.cornerRadius).fill(rowFill(isOn)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listsEditorPointingHand()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private func mark(_ isOn: Bool) -> some View {
        switch layout.mark {
        case .circle:
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .foregroundColor(isOn ? palette.accent : palette.textMuted)
        case .check:
            if isOn {
                Image(systemName: "checkmark")
                    .listsEditorFont(layout.markSize, weight: .semibold)
                    .foregroundColor(palette.accent)
            }
        }
    }

    private func rowFill(_ isOn: Bool) -> Color {
        switch layout.mark {
        case .circle: return palette.bgSecondary
        case .check: return isOn ? palette.accent.opacity(layout.chosenTint) : Color.clear
        }
    }
}

/// A list's icon: the iOS image view, or the Mac's own icon.
private struct ListsEditorIcon: View {
    let list: TaskList
    let size: CGFloat

    var body: some View {
        #if os(macOS)
        MacListIcon(list: list, size: size)
        #else
        ListImageView(list: list, size: size)
        #endif
    }
}

private extension View {
    /// The Mac's text follows View ▸ Bigger (ADEV-406); iOS's rows use the body style.
    @ViewBuilder
    func listsEditorFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        #if os(macOS)
        macFont(.system(size: size, weight: weight))
        #else
        font(Theme.Typography.body())
        #endif
    }

    /// A pointing hand on hover, on the Mac.
    @ViewBuilder
    func listsEditorPointingHand() -> some View {
        #if os(macOS)
        macPointingHand()
        #else
        self
        #endif
    }
}
