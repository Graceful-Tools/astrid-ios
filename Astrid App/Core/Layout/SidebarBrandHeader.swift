import SwiftUI

/// The sidebar's brand header: logo and wordmark left, the bell and search far right (AITD-494).
///
/// Web's sidebar opens with this row (AWTD-1180), and Jon asked for it "across interfaces", so
/// iPhone, iPad and Mac draw the one view rather than three that agree today. The colours are
/// the caller's because the two apps resolve their themes differently; everything about the
/// arrangement is here.
struct SidebarBrandHeader: View {
    /// 20% up from 24 and 18 (AITD-502). The sidebar's list rows put their icons in a column
    /// this wide, so the icons line up under the logo and the names under the wordmark.
    static let logoSize: CGFloat = 28.8
    static let wordmarkSize: CGFloat = 21.6
    /// Between the logo and the wordmark.
    static let spacing: CGFloat = 8

    let primary: Color
    let muted: Color
    /// Search is what the main pane is showing, so the icon reads as current, as web's does.
    let isSearchActive: Bool
    var notifications: NotificationsModel = .shared
    /// A row in the bell's list opened its task: a drawer closes.
    var onOpenedNotification: () -> Void = {}
    let onSearch: () -> Void

    @ObservedObject private var serverCapabilities = ServerCapabilityService.shared

    var body: some View {
        HStack(spacing: Self.spacing) {
            if let character = Brand.characterImage {
                Image(character)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: Self.logoSize, height: Self.logoSize)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
            }
            Text(serverCapabilities.capabilities.brand.resolvedWordmark)
                .font(.system(size: Self.wordmarkSize, weight: .semibold))
                .foregroundColor(primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            // The bell, then search, as web's sidebar has them (ADEV-1407).
            HStack(spacing: Theme.spacing4) {
                NotificationBell(muted: muted, model: notifications, onOpened: onOpenedNotification)
                Button(action: onSearch) {
                    SidebarHeaderIcon(systemName: "magnifyingglass", color: isSearchActive ? primary : muted)
                }
                .buttonStyle(.plain)
                #if os(macOS)
                .macPointingHand()
                .help(NSLocalizedString("actions.search", comment: ""))
                #endif
                .accessibilityLabel(NSLocalizedString("actions.search", comment: ""))
                .accessibilityIdentifier("sidebar.headerSearch")
            }
        }
    }
}

/// One of the header's icons. The symbols differ in size, so each stands centred in the same
/// square and the buttons line up.
struct SidebarHeaderIcon: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16))
            .foregroundColor(color)
            .frame(width: Theme.spacing20, height: Theme.spacing20)
            .padding(6)
            .contentShape(Rectangle())
    }
}
