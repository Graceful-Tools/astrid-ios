//  TouchSelecting.swift
//  Selecting several tasks by touch, the one wiring every surface uses (ADEV-1439). A list, a
//  project's list view and both boards (a list's and a project's) each keep a `TouchSelection`,
//  describe what they show as a `TouchSelectionScope`, and attach three pieces to it:
//   - `touchSelectable` on each row or card: a long press selects, a tap toggles while anything is
//     selected and opens otherwise, and a press that becomes a drag lets go (ADEV-1327)
//   - `TouchSelectionFooter` where the composer goes: the selection bar takes its place
//   - `touchSelectionHost` around the surface: a task that leaves leaves the selection, and Delete
//     asks first

import SwiftUI

/// A surface's selection and the tasks it is showing.
struct TouchSelectionScope {
    @Binding var selection: TouchSelection
    /// What the bar acts on: the cached tasks, each once, in the order shown.
    let rows: [Task]
    let displayed: [String]

    init(_ selection: Binding<TouchSelection>, rows: [Task]) {
        _selection = selection
        self.rows = rows
        displayed = rows.map(\.id)
    }

    /// For a surface that draws copies of the tasks (a project's carry its chips as their lists) or
    /// one task in two sections: the bar must write from the cached task, and count it once.
    init(_ selection: Binding<TouchSelection>, shown: [Task], held: [String: Task]) {
        self.init(selection, rows: TouchSelection.rows(shown: shown, held: held))
    }

    var isActive: Bool { selection.isActive }

    func contains(_ id: String) -> Bool { selection.ids.contains(id) }
}

/// The composer, or the selection bar in its place while tasks are selected.
struct TouchSelectionFooter<Composer: View>: View {
    let scope: TouchSelectionScope
    @ViewBuilder let composer: Composer

    var body: some View {
        #if os(iOS)
        if scope.isActive {
            TouchSelectionBar(selection: scope.$selection, rows: scope.rows)
        } else {
            composer
        }
        #else
        composer  // the Mac selects with Shift and ⌘ and has no bar
        #endif
    }
}

extension View {
    /// A row or card's touches. A nil `scope` is a surface with no selection: a tap opens.
    func touchSelectable(_ id: String, in scope: TouchSelectionScope?,
                         onOpen: @escaping () -> Void) -> some View {
        modifier(TouchSelectable(id: id, scope: scope, onOpen: onOpen))
    }

    /// Around the whole surface, so the last task leaving it leaves the selection too.
    func touchSelectionHost(_ scope: TouchSelectionScope) -> some View {
        modifier(TouchSelectionDeleteAlert(selection: scope.$selection, displayed: scope.displayed))
    }
}

private struct TouchSelectable: ViewModifier {
    let id: String
    let scope: TouchSelectionScope?
    let onOpen: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .modifier(TaskRowTouch(onTap: tap,
                                   onLongPress: scope == nil ? nil : { Haptics.impact(.medium); select() },
                                   onDrag: { scope?.selection.dropped(id) }))
            .accessibilityActions {
                if scope != nil {
                    Button(NSLocalizedString("selection.touch.select", comment: ""), action: select)
                }
            }
        #else
        content.onTapGesture(perform: onOpen)
        #endif
    }

    private func select() {
        guard let scope else { return }
        scope.selection.select(id, displayed: scope.displayed)
    }

    private func tap() {
        if let scope, scope.selection.tap(id, displayed: scope.displayed) == .toggled { return }
        onOpen()
    }
}
