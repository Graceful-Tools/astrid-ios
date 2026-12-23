//  PickerSheet.swift
//  The sheet a field's picker opens in (ADEV-1149), and the ground every picker sheet stands on.
//  Date, Time, Repeat and Who each built the same navigation bar, Close button and scroll view,
//  and none of them set a ground, so in Dark they stood on the system's neutral black while the
//  task details behind them were the theme's navy.

import SwiftUI

/// A titled sheet with Close at the leading edge and `content` scrolling under it.
struct PickerSheet<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            // Scrolls: the quick picks plus a whole calendar are taller than an iPad form sheet, and
            // a bare VStack clipped the overflow at BOTH ends, so "No due date" could not be reached
            // (AITD-511). A ScrollView hands its content the IDEAL width, so the rows are told to
            // fill (42013da7).
            ScrollView {
                content().frame(maxWidth: .infinity)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            // Every picker sheet closes the same way (42013da7): one word, same place.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("actions.close", comment: "Close"), action: onClose)
                        .accessibilityIdentifier("sheet.close")
                }
            }
        }
        .pickerSheetGround()
    }
}

extension View {
    /// The theme's ground behind a sheet that opens from a task: the task details' own face, so the
    /// rows on it read as they do there.
    func pickerSheetGround() -> some View {
        modifier(PickerSheetGround())
    }
}

private struct PickerSheetGround: ViewModifier {
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.presentationBackground {
            TaskDetailsSurface(theme: themeMode.resolved(for: colorScheme))
        }
    }
}
