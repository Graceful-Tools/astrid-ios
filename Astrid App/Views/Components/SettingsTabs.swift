//  SettingsTabs.swift
//  iPhone/iPad: the tabs of a settings sheet, a strip over pages that swipe. List Settings' own, which
//  Project settings shares (ADEV-1679). The Mac's is `MacSettingsTabs`.

#if os(iOS)
import SwiftUI

struct SettingsTabs<Content: View>: View {
    struct Tab: Identifiable {
        let id: String
        let titleKey: String
        let icon: String
    }

    let tabs: [Tab]
    @Binding var selection: String
    @ViewBuilder let content: (String) -> Content
    @ThemedPalette private var palette

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selection) {
                ForEach(tabs) { tab in
                    Label(NSLocalizedString(tab.titleKey, comment: ""), systemImage: tab.icon)
                        .tag(tab.id)
                }
            }
            .pickerStyle(.segmented)
            .padding(Theme.spacing16)

            Divider()

            TabView(selection: $selection) {
                ForEach(tabs) { tab in
                    content(tab.id)
                        .tag(tab.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // The tabs are pages of one TabView, so a field focused on Admin stays first
            // responder after the user moves away: the keyboard sat over Filters with nothing
            // to type into, and opening the Who menu over it stalled the app (AITD-524).
            .onChange(of: selection) {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .background(palette.bgPrimary)
    }
}
#endif
