//  MacListPicker.swift
//  Astrid for Mac — choosing which lists a task belongs to.
//
//  There was no such control. The detail and the board card both DREW the task's
//  lists as chips, with an em-dash when there were none, and neither attached
//  anything you could click — which is what "list selecting isn't working on the
//  Mac app" turned out to mean. Not a broken control: a missing one.
//
//  Membership is multi-select (a task can live in several lists) and may be
//  empty (My Tasks only), so this is a checklist, not a single-choice menu.

#if os(macOS)
import SwiftUI

struct MacListPicker: View {
    let selectedIds: [String]
    let lists: [TaskList]
    let onToggle: (String) -> Void
    /// Owned by the caller so the "focus lists" keyboard shortcut can open it.
    @Binding var isPresented: Bool

    /// The chips: the chosen lists in the sidebar's order, the rule iOS's badges draw (ADEV-959).
    static func chips(for ids: [String], in lists: [TaskList]) -> [TaskList] {
        ListsEditor.chosen(ids, in: lists)
    }

    private var selectedLists: [TaskList] { Self.chips(for: selectedIds, in: lists) }

    @ObservedObject private var picks = ListPicks.shared

    /// The lists a task can be filed in, in the sidebar's order — the core's answer, the one iOS's
    /// picker reads (`listPicks`, CONTRACTS D28/D50; AITD-461). Asked as the chips appear, so it
    /// has answered long before the popover opens.
    var selectableLists: [TaskList] {
        ListPicks.lists("", in: lists) ?? []
    }

    var body: some View {
        Button { isPresented = true } label: { chips }
            .buttonStyle(.plain)
            .macPointingHand()
            .accessibilityLabel(NSLocalizedString("picker.add_to_lists", comment: ""))
            .popover(isPresented: $isPresented, arrowEdge: .bottom) { picker }
            .task { await ListPicks.ask("") }
    }

    private var chips: some View {
        // Wraps BETWEEN pills (459caa56). This was a plain HStack, which never wraps — with
        // several lists it squeezed instead, and the pill's unlimited Text then pushed the name
        // onto a second line, so a pill went multi-line inside a single-line row.
        FlowLayout(spacing: 4, rowSpacing: 4) {
            ForEach(selectedLists) { list in
                HStack(spacing: 4) {
                    MacListIcon(list: list, size: 11)
                    // One line, always: a pill that wraps its own name is the bug.
                    Text(list.name).macFont(MacTypography.rowMeta).lineLimit(1)
                }
                .padding(.horizontal, 7).padding(.vertical, 2)
                .foregroundStyle(Theme.accent)
                .background(Theme.accent.opacity(0.15), in: Capsule())
            }
            if selectedLists.isEmpty {
                // A prompt, not an em-dash. The dash read as "this field has no
                // value" rather than "you can put one here".
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle")
                    Text(NSLocalizedString("picker.add_to_lists", comment: ""))
                }
                .macFont(MacTypography.rowMeta)
                .foregroundStyle(Theme.textMuted)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
            }
        }
        .contentShape(Rectangle())
    }

    /// The rows are the shared `ListsEditor` (ADEV-959), the checklist iOS task details draws.
    /// The popover STAYS open: membership is multi-select, and closing after each pick would make
    /// adding a task to three lists three round trips.
    private var picker: some View {
        ListsEditor(lists: selectableLists, selectedIds: Set(selectedIds), layout: .mac, onToggle: onToggle)
            .padding(10)
            .frame(width: 240, alignment: .leading)
    }
}

extension ListsEditor.Layout {
    /// The Mac popover's rows, as MacListPicker always drew them.
    static let mac = ListsEditor.Layout(iconSize: 12, rowSpacing: 2, iconSpacing: 6,
                                        rowHorizontalPadding: 8, rowVerticalPadding: 5,
                                        cornerRadius: 5, maxHeight: 260, mark: .check,
                                        fontSize: 12, markSize: 10, chosenTint: 0.10,
                                        emptyStatePadding: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8),
                                        centersEmptyState: false)
}
#endif
