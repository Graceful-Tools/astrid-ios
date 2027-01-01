//  NotificationBell.swift
//  The bell in the sidebar's header and the list it opens, drawn once for iPhone, iPad and Mac
//  (ADEV-1407; web `components/notification-bell.tsx` and `notification-bell-popover.tsx`).
//
//  A popover on the Mac and iPad, a sheet on iPhone. Hidden, with nothing said, when there is no
//  account or no server to be told by.

import SwiftUI

struct NotificationBell: View {
    let muted: Color
    @ObservedObject var model: NotificationsModel
    /// After a row opened its task or messages: the drawer the bell sits in closes.
    var onOpened: () -> Void = {}

    @ObservedObject private var auth = AuthManager.shared
    @ObservedObject private var connection = ConnectionModeManager.shared
    @State private var isOpen = false

    /// Below the bell, which sits at the top of the window. The Mac names the edge of the bell the
    /// popover leaves from, iOS the edge of the popover its arrow is on (`QuickPickerGeometry`):
    /// the Mac's `.bottom` on an iPad opened it above, in a strip 50pt tall.
    #if os(macOS)
    static let opensBelow: Edge = .bottom
    #else
    static let opensBelow: Edge = .top
    #endif

    var body: some View {
        if NotificationsModel.isOffered(userId: auth.userId, isLocalOnly: connection.currentMode == .offlineOnly) {
            Button {
                isOpen = true
            } label: {
                SidebarHeaderIcon(systemName: "bell", color: muted)
                    .overlay(alignment: .topTrailing) { badge }
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .macPointingHand()
            .help(NotificationsWording.title)
            #endif
            .accessibilityLabel(NotificationsWording.accessibilityLabel(unread: model.unreadCount))
            .accessibilityIdentifier("sidebar.notifications")
            .popover(isPresented: $isOpen, arrowEdge: Self.opensBelow) {
                NotificationListContent(model: model, onOpen: open)
                    // Read only where a popover becomes a sheet, which is the phone.
                    .presentationDetents([.medium, .large])
            }
            // On appear, and again for whoever signs in next.
            .task(id: auth.userId) { await model.load() }
            .onChange(of: isOpen) { _, open in
                if open { _Concurrency.Task { await model.load() } }
            }
        }
    }

    @ViewBuilder private var badge: some View {
        if let text = NotificationsWording.badge(unread: model.unreadCount) {
            Text(verbatim: text)
                .font(Theme.Typography.caption2())
                .fontWeight(.medium)
                .foregroundColor(BoardQuestionBadge.style.text)
                .padding(.horizontal, Theme.spacing4)
                .frame(minWidth: Theme.spacing16, minHeight: Theme.spacing16)
                .background(Capsule().fill(BoardQuestionBadge.style.fill))
                .fixedSize()
                .offset(x: Theme.spacing2, y: -Theme.spacing2)
                .allowsHitTesting(false)
        }
    }

    private func open(_ subject: NotificationSubject) {
        isOpen = false
        model.open(subject)
        onOpened()
    }
}

/// What the bell opens: the title and Mark all read, then the latest notifications.
struct NotificationListContent: View {
    /// Web's `--popover-wide-width`, and taller than its `max-h-96` for the larger rows. For the
    /// popover: a sheet fills its width.
    static let width: CGFloat = 352
    static let popoverHeight: CGFloat = 520

    @ObservedObject var model: NotificationsModel
    let onOpen: (NotificationSubject) -> Void
    /// Whose messages a chat mention can open.
    @ObservedObject private var listService = ListService.shared
    @ThemedPalette private var palette

    var body: some View {
        VStack(spacing: .zero) {
            header
            Divider()
            if let error = model.errorMessage {
                Text(error)
                    .foregroundColor(palette.errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.spacing20)
                    .padding(.vertical, Theme.spacing16)
            }
            if !model.items.isEmpty {
                ScrollView { rows }
            } else if model.isLoading {
                HStack(spacing: Theme.spacing8) {
                    ProgressView().controlSize(.small)
                    Text(NSLocalizedString("messages.loading", comment: ""))
                }
                .modifier(Notice(color: palette.textMuted))
            } else if model.errorMessage == nil {
                Text(NSLocalizedString("notificationBell.allCaughtUp", comment: ""))
                    .modifier(Notice(color: palette.textMuted))
            }
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.body())
        .frame(idealWidth: Self.width, maxWidth: .infinity, idealHeight: model.items.isEmpty ? nil : Self.popoverHeight,
               maxHeight: .infinity, alignment: .top)
        .background(palette.surface)
        #if os(macOS)
        .frame(width: Self.width)
        #else
        .presentationBackground(palette.surface)
        #endif
        // A container, or its identifier replaces the ones inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notifications.list")
    }

    private var header: some View {
        HStack {
            Text(NotificationsWording.title)
                .font(Theme.Typography.headline())
                .foregroundColor(palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.spacing8)
            Button {
                _Concurrency.Task { await model.markAllRead() }
            } label: {
                // Not a Label, which sets its icon far from its words here.
                HStack(spacing: Theme.spacing4) {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                    Text(NSLocalizedString("notificationBell.markAllRead", comment: ""))
                }
                .font(Theme.Typography.subheadline())
                .foregroundColor(model.unreadCount == 0 ? palette.textMuted : palette.textPrimary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.unreadCount == 0)
            .accessibilityIdentifier("notifications.markAllRead")
        }
        .padding(.horizontal, Theme.spacing20)
        // Clear of the sheet's grabber and rounded corners.
        .padding(.top, Theme.spacing24)
        .padding(.bottom, Theme.spacing16)
    }

    private var rows: some View {
        VStack(spacing: .zero) {
            ForEach(model.items) { item in
                if let subject = item.subjectToOpen(hasMessages: hasMessages) {
                    Button { onOpen(subject) } label: { NotificationRow(item: item) }
                        .buttonStyle(.plain)
                        #if os(macOS)
                        .macPointingHand()
                        #endif
                } else {
                    NotificationRow(item: item)
                }
                Divider()
            }
        }
    }

    private func hasMessages(listId: String) -> Bool {
        MessagesOpening.isPossible(listId: listId, lists: listService.lists, userId: AuthManager.shared.userId)
    }

    private struct Notice: ViewModifier {
        let color: Color

        func body(content: Content) -> some View {
            content
                .foregroundColor(color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.spacing32)
                .padding(.horizontal, Theme.spacing20)
        }
    }
}

/// What happened, to which task, and when, in a comment's text sizes with the time underneath as
/// a comment has it. Unread stands on a faint ground.
struct NotificationRow: View {
    let item: InboxNotification
    @ThemedPalette private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text(verbatim: NotificationsWording.headline(item))
                .fontWeight(.medium)
                .foregroundColor(palette.textPrimary)
                .multilineTextAlignment(.leading)
            Text(verbatim: NotificationsWording.detail(item))
                .foregroundColor(palette.textMuted)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let when = NotificationsWording.when(item) {
                Text(verbatim: when)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textMuted)
            }
        }
        .font(Theme.Typography.body())
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.isRead ? palette.surface : palette.bgTertiary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notifications.row")
    }
}
