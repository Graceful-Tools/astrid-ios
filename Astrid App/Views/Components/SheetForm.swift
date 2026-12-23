//  SheetForm.swift
//  A Form that opens in a sheet (ADEV-1151). A bare Form paints the system's grouped ground and
//  rows, so in Dark the project and member forms were neutral black and grey over the theme's navy.
//  This one leaves the ground to `pickerSheetGround()` and puts its rows on the theme's secondary.
//  The Mac's sheets keep the system's grouped form.

import SwiftUI

struct SheetForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    #if os(iOS)
    @AppStorage("themeMode") private var themeMode: ThemeMode = .ocean
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Group(content: content)
                .listRowBackground(AstridTokens.palette(for: themeMode, colorScheme: colorScheme).bgSecondary)
        }
        .scrollContentBackground(.hidden)
        // The rows follow the theme, so the system's own text on them must too: `.primary` went
        // dark on dark when the theme and the system appearance disagreed (ADEV-228).
        .environment(\.colorScheme, themeMode.colorScheme ?? colorScheme)
    }
    #else
    var body: some View { Form(content: content) }
    #endif
}
