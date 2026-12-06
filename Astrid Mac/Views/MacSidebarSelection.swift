//  MacSidebarSelection.swift
//  Astrid for Mac — the sidebar's selection is the DS5 outline (ADEV-612).
//
//  The register (astrid-core `design/README.md`, DS5) says a list that navigates wears the accent
//  outline at `state.selection-outline-opacity`, 1.5 wide on a pointer layout, with the surface
//  untouched inside it. The sidebar is a native `List(selection:)`, so AppKit painted its own grey
//  fill and no outline. Keeping the native selection keeps the arrow keys and clicks; only the
//  drawing changes: the outline view's highlight is turned off and each row draws the outline.

#if os(macOS)
import SwiftUI
import AppKit

enum MacSidebarSelection {
    /// `size.compact.selection-outline`: the pointer layout's width.
    static let outlineWidth: CGFloat = AstridTokens.Size.Compact.selectionOutline
    static let cornerRadius: CGFloat = AstridTokens.Layout.Compact.rowRadius
    /// What the sidebar's table view highlights a selected row with: nothing, the outline does.
    static let highlightStyle: NSTableView.SelectionHighlightStyle = .none

    static func outlineColor(isSelected: Bool) -> Color {
        isSelected ? Theme.accent.opacity(AstridTokens.State.selectionOutlineOpacity) : .clear
    }
}

/// Turns off the native highlight on the table view that backs the sidebar's `List`.
struct MacSidebarHighlightSuppressor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ view: NSView, context: Context) {
        // The probe sits behind the List, so the table view is a descendant of a shared ancestor,
        // not an ancestor of the probe. Walk up to the split view's column and search down.
        DispatchQueue.main.async {
            var ancestor = view.superview
            for _ in 0..<8 {
                guard let current = ancestor else { return }
                if let table = Self.firstTable(in: current) {
                    if table.selectionHighlightStyle != MacSidebarSelection.highlightStyle {
                        table.selectionHighlightStyle = MacSidebarSelection.highlightStyle
                    }
                    return
                }
                ancestor = current.superview
            }
        }
    }

    private static func firstTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for child in view.subviews {
            if let found = firstTable(in: child) { return found }
        }
        return nil
    }
}

extension View {
    /// The DS5 outline around a sidebar row, drawn just outside the row's content.
    func macSidebarSelected(_ isSelected: Bool) -> some View {
        background {
            RoundedRectangle(cornerRadius: MacSidebarSelection.cornerRadius)
                .strokeBorder(MacSidebarSelection.outlineColor(isSelected: isSelected),
                              lineWidth: MacSidebarSelection.outlineWidth)
                .padding(.horizontal, -AstridTokens.Space.s8)
                .padding(.vertical, -AstridTokens.Space.s4)
                .allowsHitTesting(false)
        }
    }

    /// Tag a sidebar row for the `List`'s selection and draw its DS5 outline when it is the one.
    func macSidebarTag(_ id: String, selection: String?) -> some View {
        macSidebarSelected(selection == id).tag(Optional(id))
    }

    /// Hide AppKit's own selection fill on the sidebar `List` (the outline replaces it).
    func macSidebarNativeHighlightOff() -> some View {
        background(MacSidebarHighlightSuppressor())
    }
}
#endif
