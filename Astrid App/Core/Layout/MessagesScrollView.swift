//  MessagesScrollView.swift
//  The scrolling half of Messages on iPhone, iPad and Mac (ADEV-1576), one rule as on the web
//  (ADEV-1573): stay at the newest line until the reader scrolls up, then leave them where they are.
//  A list that only scrolled when a message arrived lost the newest line to a picture that loaded
//  late, the keyboard, or a composer that grew, and threw a reader who loaded older messages back
//  to the bottom.

import SwiftUI

struct MessagesScrollView<Content: View>: View {
    let messages: [ChatMessage]
    let currentUserId: String?
    @ViewBuilder let content: () -> Content

    @State private var follow = MessagesFollow()

    private static var contentId: String { "messages.content" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: .zero) { content() }.id(Self.contentId)
            }
            .modifier(MessagesGeometryReader { old, new in
                if follow.moved(from: old, to: new) { showNewest(proxy, animated: follow.hasLanded) }
            })
            .onChange(of: messages.last?.stableId) { _, _ in
                // The reader's own message always shows; anybody else's only to a reader at the end.
                if let last = messages.last, last.isPending, last.authorId == currentUserId { follow.isFollowing = true }
                if follow.isFollowing { showNewest(proxy, animated: true) }
            }
            .onChange(of: messages.first?.stableId) { old, _ in
                // Older messages came in above: keep the line that was first at the top.
                guard !follow.isFollowing, let old, messages.contains(where: { $0.stableId == old }) else { return }
                proxy.scrollTo(old, anchor: .top)
            }
            .onAppear { showNewest(proxy, animated: false) }
        }
    }

    private func showNewest(_ proxy: ScrollViewProxy, animated: Bool) {
        #if os(macOS)
        // A Mac window that is covered or on another desktop runs no animation, so a glide never
        // arrives and the newest line stays out of view.
        proxy.scrollTo(Self.contentId, anchor: .bottom)
        #else
        withAnimation(animated ? .easeOut(duration: AstridTokens.Motion.mediumDuration) : nil) {
            proxy.scrollTo(Self.contentId, anchor: .bottom)
        }
        #endif
    }
}

/// Where a scroll view is, as far as the rule needs.
nonisolated struct MessagesGeometry: Equatable {
    var contentHeight: CGFloat = 0
    var viewHeight: CGFloat = 0
    /// The content's offset, growing downward.
    var offset: CGFloat = 0

    /// How far the newest line is below the bottom edge.
    var below: CGFloat { contentHeight - viewHeight - offset }

    func hasSameSizes(as other: Self) -> Bool {
        contentHeight == other.contentHeight && viewHeight == other.viewHeight
    }
}

/// Whether Messages follow the newest line.
nonisolated struct MessagesFollow: Equatable {
    /// Nearer the end than this counts as at it.
    static let slack: CGFloat = 40

    var isFollowing = true
    /// The newest line has been reached once, so what follows may glide instead of jump.
    private(set) var hasLanded = false

    /// Takes in a move. True when the view should go back to the newest line.
    mutating func moved(from old: MessagesGeometry, to new: MessagesGeometry) -> Bool {
        if new.below <= Self.slack {
            isFollowing = true
            hasLanded = true
        } else if new.hasSameSizes(as: old), new.offset < old.offset {
            // Only a reader goes up while nothing changes size. By the offset and not the scroll
            // phase, which a mouse wheel does not report.
            isFollowing = false
        }
        return isFollowing && new.below > 0 && !new.hasSameSizes(as: old)
    }
}

/// Reports every move and change of size. macOS 14 has no such report: there the list still opens at
/// the newest line and follows new messages.
private struct MessagesGeometryReader: ViewModifier {
    let action: (MessagesGeometry, MessagesGeometry) -> Void

    init(action: @escaping (MessagesGeometry, MessagesGeometry) -> Void) { self.action = action }

    func body(content: Content) -> some View {
        if #available(macOS 15.0, iOS 18.0, *) {
            content.onScrollGeometryChange(for: MessagesGeometry.self) { geometry in
                MessagesGeometry(contentHeight: geometry.contentSize.height + geometry.contentInsets.bottom,
                                 viewHeight: geometry.bounds.height, offset: geometry.bounds.minY)
            } action: { old, new in action(old, new) }
        } else {
            content
        }
    }
}
