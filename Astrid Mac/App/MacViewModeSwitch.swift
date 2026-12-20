import SwiftUI

/// The Mac title bar's view switch (ADEV-1024), drawn by the decision iOS's header reads too
/// (`viewModeSwitchPresentation`): one view draws nothing; two draw one button naming the view a
/// click switches to; three keep the segmented picker.
struct MacViewModeSwitch: View {
    let modes: [MacRootView.ContentMode]
    @Binding var mode: MacRootView.ContentMode

    var body: some View {
        switch viewModeSwitchPresentation(options: modes, current: mode) {
        case .hidden:
            EmptyView()
        case .toggle(let other):
            Button { mode = other } label: {
                Label(NSLocalizedString(MacViewMode.titleKey(for: other), comment: ""),
                      systemImage: MacViewMode.symbol(for: other))
            }
            .help(NSLocalizedString(MacViewMode.titleKey(for: other), comment: ""))
            .accessibilityValue(Text(NSLocalizedString(MacViewMode.titleKey(for: mode), comment: "")))
        case .menu(let modes):
            Picker(NSLocalizedString("mac.view", comment: ""), selection: $mode) {
                ForEach(modes, id: \.self) { option in
                    Image(systemName: MacViewMode.symbol(for: option)).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}
