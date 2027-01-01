//  SettingsGroup.swift
//  One group of settings, drawn as each platform draws one: a form section on iPhone and iPad, a card
//  on the Mac. For settings written once for both (ADEV-1679).

import SwiftUI

struct SettingsGroup<Content: View>: View {
    /// Nil draws no heading.
    var title: String?
    /// The Mac card's icon, beside its title.
    let systemImage: String
    /// A line about the group: under it on iPhone and iPad, under the title on the Mac.
    var note: String?
    /// It deletes or leaves something. The Mac card says so with its border.
    var destructive = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(macOS)
        MacSettingsCard(systemImage: systemImage, title: title, description: note,
                        tone: destructive ? .danger : .standard, content: content)
        #else
        if let note {
            Section(content: content, header: { if let title { Text(title) } }, footer: { Text(note) })
        } else if let title {
            Section(title, content: content)
        } else {
            Section(content: content)
        }
        #endif
    }
}
