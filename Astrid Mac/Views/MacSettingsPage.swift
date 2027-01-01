//  MacSettingsPage.swift
//  Astrid for Mac — the one design for a settings surface (ADEV-395).
//
//  Jon, 2026-11-28: "Project Settings design is horrible … Doesn't respond to font size change,
//  width of the modal is wrong … Design of web settings is actually much, much better. Let's adapt
//  the web overall settings as a design standard and then apply it to list settings, project
//  settings, etc."
//
//  So this is web's settings page (`components/Settings/*`), drawn natively:
//
//  - a header: the page's icon, a bold title and one muted line saying what the page is for;
//  - one readable column (web's `max-w-2xl`), centred, that scrolls inside the window;
//  - titled cards on the secondary surface with a hairline border (web's `Card` with
//    `CardHeader` / `CardTitle` / `CardDescription` / `CardContent`);
//  - a label ABOVE each field, never a placeholder standing in for one;
//  - the actions in a bar pinned below the scroll, so Save never scrolls away.
//
//  Every font goes through `.macFont`, so View ▸ Bigger / Smaller reaches every word. The surface
//  is `Theme.bgPrimary` (white in Ocean, which Jon called fine for settings), carried by
//  `macThemedSurface()` so system-drawn controls stay legible on it.

#if os(macOS)
import SwiftUI

/// Sizes for a settings surface: the window and the column inside it. Pure, so it is tested.
enum MacSettingsLayout {
    /// The column's widest (web `max-w-2xl`, 42rem).
    static let columnMaxWidth: CGFloat = MacLayout.settingsColumnMaxWidth

    /// The window: the List Settings size (AITD-553: wider where there is room, tall enough for
    /// the longest tab), so every settings window is one size and not each its own guess.
    static func windowSize(screen: CGSize) -> CGSize {
        MacListChrome.settingsPopoverSize(screen: screen)
    }

    static var windowSize: CGSize {
        windowSize(screen: NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900))
    }
}

/// The scrolling column on its own (ADEV-398): web's readable width, centred, cards stacked in
/// it. For settings that save as they change (the Settings window's panels, List Settings' tabs),
/// which have no Save to pin, and for a host that draws its own header.
struct MacSettingsColumn<Content: View>: View {
    var padding: CGFloat = Theme.spacing24
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing20) {
                content()
            }
            .frame(maxWidth: MacSettingsLayout.columnMaxWidth, alignment: .leading)
            .padding(padding)
            .frame(maxWidth: .infinity)
        }
        .macThemedSurface()
    }
}

/// The page: header, scrolling column of cards, and a pinned action bar.
struct MacSettingsPage<Content: View, Actions: View>: View {
    let systemImage: String
    let title: String
    var subtitle: String?
    @ViewBuilder var content: () -> Content
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        MacSettingsColumn {
            MacSettingsHeader(systemImage: systemImage, title: title, subtitle: subtitle)
            content()
        }
        // The action bar sits below the scroll, never inside it, so Save never scrolls away.
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: Theme.spacing8) {
                Spacer()
                actions()
            }
            .padding(.horizontal, Theme.spacing24)
            .padding(.vertical, Theme.spacing12)
            .background(Theme.bgPrimary)
            .overlay(alignment: .top) { Divider() }
        }
        .macThemedSurface()
    }
}

/// The page's header: icon, title, and what the page is for.
struct MacSettingsHeader: View {
    let systemImage: String
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            Image(systemName: systemImage)
                .macFont(.title)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(title)
                    .macFont(.title2).bold()
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .macFont(.callout)
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// How a card reads: an ordinary group of settings, or one that destroys or leaves (web's
/// Danger Zone card, with a red title and border).
enum MacSettingsCardTone: Equatable {
    case standard, danger
}

/// A titled card: what a group of settings is, a muted line about it, then its controls.
struct MacSettingsCard<Content: View>: View {
    var systemImage: String?
    /// Nil draws the controls alone.
    var title: String?
    var description: String?
    var tone: MacSettingsCardTone = .standard
    @ViewBuilder var content: () -> Content

    private var titleColor: Color { tone == .danger ? Theme.errorInk : Theme.textPrimary }
    private var iconColor: Color { tone == .danger ? Theme.errorInk : Theme.textSecondary }
    private var borderColor: Color { tone == .danger ? Theme.errorInk : Theme.border }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            if title != nil || description != nil {
                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    if let title {
                        Label {
                            Text(title).macFont(.headline).foregroundStyle(titleColor)
                        } icon: {
                            if let systemImage {
                                Image(systemName: systemImage).macFont(.headline).foregroundStyle(iconColor)
                            }
                        }
                        .accessibilityAddTraits(.isHeader)
                    }
                    if let description, !description.isEmpty {
                        Text(description)
                            .macFont(.callout)
                            .foregroundStyle(Theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            // The controls take the Mac text size too: a Picker, Toggle or LabeledContent sets no
            // font of its own, so without this only the card's title followed View ▸ Bigger.
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                content()
            }
            .macFont(.body)
        }
        .padding(Theme.spacing16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bgSecondary, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLarge).strokeBorder(borderColor))
    }
}

/// A field with its label above it, in the Mac text size.
struct MacSettingsField<Content: View>: View {
    let label: String
    var help: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text(label).macFont(.subheadline).bold().foregroundStyle(Theme.textSecondary)
            content()
            if let help, !help.isEmpty {
                Text(help).macFont(.caption).foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A settings popover in tabs: header, tab strip, the tab's own content and Done. List Settings and
/// Project settings (ADEV-1679) are both this one. The header, the strip and Done take what they need
/// and the content takes the rest, scrolling inside it — never the reverse (AITD-483).
struct MacSettingsTabs<Tab: Hashable, Content: View>: View {
    let systemImage: String
    let title: String
    var subtitle: String?
    let tabs: [(tab: Tab, title: String)]
    @Binding var selection: Tab
    let stripIdentifier: String
    let onDone: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            MacSettingsHeader(systemImage: systemImage, title: title, subtitle: subtitle)
            // A strip that shares the width, not a segmented control: that one would not shrink
            // below its labels and pushed the window's content off both sides (ADEV-605).
            MacSettingsTabStrip(tabs: tabs, selection: $selection)
                .accessibilityIdentifier(stripIdentifier)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack {
                Spacer()
                Button(NSLocalizedString("actions.done", comment: ""), action: onDone)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return)
            }
        }
        .padding(Theme.spacing20)
    }
}

/// A settings window's tabs (ADEV-605): one row, each tab an equal share of the width, the chosen
/// one filled with the selection colour. A tab's label shrinks a little before it would overflow.
///
/// It replaced List Settings' segmented control. That control never shrinks below its labels'
/// width, so with an editor's five tabs it grew the window's whole stack past the popover, which
/// centred it and clipped every card's left edge (Jon's screenshot on ADEV-605).
struct MacSettingsTabStrip<Tab: Hashable>: View {
    let tabs: [(tab: Tab, title: String)]
    @Binding var selection: Tab

    /// A label may shrink this far before it truncates.
    static var minimumLabelScale: CGFloat { 0.75 }

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            ForEach(tabs, id: \.tab) { entry in
                let selected = entry.tab == selection
                Button { selection = entry.tab } label: {
                    Text(entry.title)
                        .macFont(.callout)
                        .fontWeight(selected ? .semibold : .regular)
                        .lineLimit(1)
                        .minimumScaleFactor(Self.minimumLabelScale)
                        .foregroundStyle(selected ? Theme.textSelected : Theme.textSecondary)
                        .padding(.vertical, Theme.spacing8)
                        .padding(.horizontal, Theme.spacing4)
                        .frame(maxWidth: .infinity)
                        .background(selected ? Theme.bgSelected : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(Theme.spacing4)
        .background(Theme.bgSecondary, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
    }
}
#endif
