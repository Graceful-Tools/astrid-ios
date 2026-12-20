//  AssigneeEditor.swift
//  The one Who editor (ADEV-959). Compiled into the iOS and Mac targets: iOS task details'
//  `InlineAssigneePicker`, iOS quick add's sheet and the Mac's `MacAssigneePicker` popover are
//  layouts of this view. They own what is around it (the trigger, the ×, "Someone else", the
//  sheet or popover, and what a tap saves); none of them draws its own rows.

import SwiftUI

/// One choice in the Who editor: nobody, or a person or agent from the core's answer
/// (`assigneeOptions`, CONTRACTS D47).
struct AssigneeRow: Identifiable, Equatable {
    /// nil means "no one".
    let userId: String?
    let user: User?
    let isCurrentUser: Bool

    var id: String { userId ?? "__unassigned__" }
    var isUnassigned: Bool { userId == nil }
    var isAIAgent: Bool { user?.isAIAgent == true }

    var displayName: String {
        guard let user else { return Self.unassignedLabel }
        return user.displayName
    }

    /// What an unassigned task is called on every platform (task 6c891bce). iOS task details used
    /// to draw the English literal here, untranslated.
    static let unassignedLabel = NSLocalizedString("assignee.unassigned", comment: "Unassigned")

    /// The editor's rows from the core's people: "no one" first, then the people in the core's
    /// order (agents, you, everyone by name). Only the shaping is the app's; who and in what
    /// order is the core's.
    static func rows(people: [User], currentUserId: String?) -> [AssigneeRow] {
        [AssigneeRow(userId: nil, user: nil, isCurrentUser: false)]
            + people.map { AssigneeRow(userId: $0.id, user: $0, isCurrentUser: $0.id == currentUserId) }
    }

    /// The line under a row's name on iOS: "You", "AI Agent", or nothing. One key for the agent
    /// line on both iOS surfaces (quick add used to read `profile.ai_agent`).
    var subtitleKey: String? {
        if isCurrentUser { return "assignee.you" }
        if isAIAgent { return "picker.ai_agent" }
        return nil
    }
}

/// How the Who editor's rows look on one surface. Each surface is one of these, not its own view.
struct AssigneeEditorLayout: Equatable {
    enum Fill: Equatable {
        /// iOS task details: every row on a filled card.
        case always
        /// iOS quick add: the chosen row filled and outlined in the accent.
        case chosenOutlined
        /// Mac: no fill.
        case none
    }
    enum Subtitle: Equatable {
        /// iOS: "You" / "AI Agent" under the name.
        case below
        /// Mac: "(you)" beside the name, nothing for an agent.
        case inlineYou
    }

    let avatarSize: CGFloat
    let rowSpacing: CGFloat
    /// Between the face, the name and the mark.
    let itemSpacing: CGFloat
    let rowHorizontalPadding: CGFloat
    let rowVerticalPadding: CGFloat
    let cornerRadius: CGFloat
    let fill: Fill
    let subtitle: Subtitle
    /// The least room before the mark; nil is the stack's default.
    var minMarkGap: CGFloat?
    /// The Mac's text sizes (they follow View ▸ Bigger); iOS uses its type styles.
    var nameSize: CGFloat = 0
    var subtitleSize: CGFloat = 0
    /// The checkmark's size and weight; nil is the body style.
    var markSize: CGFloat?

    /// Task details on iOS: what `InlineAssigneePicker` drew.
    static let detail = Self(avatarSize: 32, rowSpacing: Theme.spacing12, itemSpacing: Theme.spacing12,
                             rowHorizontalPadding: Theme.spacing12, rowVerticalPadding: Theme.spacing8,
                             cornerRadius: Theme.radiusSmall, fill: .always, subtitle: .below)
    /// Quick add's sheet on iOS: what its `AssigneeOptionButton` drew.
    static let quickAdd = Self(avatarSize: 36, rowSpacing: Theme.spacing8, itemSpacing: Theme.spacing12,
                               rowHorizontalPadding: Theme.spacing12, rowVerticalPadding: Theme.spacing8,
                               cornerRadius: Theme.radiusMedium, fill: .chosenOutlined, subtitle: .below,
                               markSize: 16)
    // The Mac's layout (`.mac`) lives with its wrapper, MacAssigneePicker.
}

/// The checklist of who a task can go to. A tap is reported; the surface decides whether it
/// chooses and closes (one assignee) or adds and removes (a board that allows several).
struct AssigneeEditor<Face: View>: View {
    typealias Layout = AssigneeEditorLayout

    let rows: [AssigneeRow]
    var layout: Layout = .detail
    /// Draws "Loading AI agents…" after the "no one" row while the agents are being fetched.
    var isLoadingAgents: Bool = false
    let isSelected: (AssigneeRow) -> Bool
    /// The row's face at the layout's size: each app draws faces its own way (the Mac's carry the
    /// task's priority).
    @ViewBuilder let face: (AssigneeRow, CGFloat) -> Face
    let onPick: (AssigneeRow) -> Void

    @ThemedPalette private var palette

    var body: some View {
        VStack(spacing: layout.rowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                rowView(row, isOn: isSelected(row))
                if index == 0, isLoadingAgents { loadingRow }
            }
        }
    }

    private var loadingRow: some View {
        HStack {
            ProgressView().scaleEffect(0.8)
            Text(NSLocalizedString("picker.loading_agents", comment: "Loading AI agents..."))
                .assigneeEditorFont(layout.subtitleSize, style: .caption1)
                .foregroundColor(palette.textMuted)
        }
        .padding(.vertical, Theme.spacing8)
    }

    private func rowView(_ row: AssigneeRow, isOn: Bool) -> some View {
        Button { onPick(row) } label: {
            HStack(spacing: layout.itemSpacing) {
                face(row, layout.avatarSize)
                names(row)
                Spacer(minLength: layout.minMarkGap)
                if isOn { mark }
            }
            .padding(.horizontal, layout.rowHorizontalPadding)
            .padding(.vertical, layout.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: layout.cornerRadius).fill(rowFill(isOn)))
            .overlay(RoundedRectangle(cornerRadius: layout.cornerRadius)
                .stroke(layout.fill == .chosenOutlined && isOn ? palette.accent : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .assigneeEditorPointingHand()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private func names(_ row: AssigneeRow) -> some View {
        switch layout.subtitle {
        case .below:
            VStack(alignment: .leading, spacing: 2) {
                Text(row.displayName)
                    .assigneeEditorFont(layout.nameSize, style: .body)
                    .foregroundColor(palette.textPrimary)
                if let key = row.subtitleKey {
                    Text(NSLocalizedString(key, comment: ""))
                        .assigneeEditorFont(layout.subtitleSize, style: .caption2)
                        .foregroundColor(palette.textMuted)
                }
            }
        case .inlineYou:
            Text(row.displayName)
                .assigneeEditorFont(layout.nameSize, style: .body)
                .foregroundColor(palette.textPrimary)
            if row.isCurrentUser {
                Text(NSLocalizedString("mac.you", comment: "(you)"))
                    .assigneeEditorFont(layout.subtitleSize, style: .caption2)
                    .foregroundColor(palette.textMuted)
            }
        }
    }

    @ViewBuilder
    private var mark: some View {
        if let size = layout.markSize {
            Image(systemName: "checkmark")
                .assigneeEditorFont(size, style: .body, weight: .semibold)
                .foregroundColor(palette.accent)
        } else {
            Image(systemName: "checkmark")
                .foregroundColor(palette.accent)
        }
    }

    private func rowFill(_ isOn: Bool) -> Color {
        switch layout.fill {
        case .always: return palette.bgSecondary
        case .chosenOutlined: return isOn ? palette.bgSecondary : Color.clear
        case .none: return Color.clear
        }
    }
}

#if !os(macOS)
/// A face in the iOS editor: the photo, initials while it loads, or the crossed-out person for
/// "no one". Task details and quick add drew this twice; quick add's initials now read two
/// letters, as the details' always did.
struct AssigneeRowFace: View {
    let row: AssigneeRow
    let size: CGFloat
    @ThemedPalette private var palette

    var body: some View {
        if let user = row.user {
            CachedAsyncImage(url: user.image.flatMap { URL(string: $0) }) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                ZStack {
                    Circle().fill(palette.accent)
                    Text(user.initials)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.accentText)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(palette.bgSecondary)
                Image(systemName: "person.slash")
                    .font(.system(size: size * 0.44))
                    .foregroundColor(palette.textMuted)
            }
            .frame(width: size, height: size)
        }
    }
}

extension AssigneeEditor where Face == AssigneeRowFace {
    /// The iOS editor, with iOS's faces.
    init(rows: [AssigneeRow], layout: Layout = .detail, isLoadingAgents: Bool = false,
         isSelected: @escaping (AssigneeRow) -> Bool, onPick: @escaping (AssigneeRow) -> Void) {
        self.init(rows: rows, layout: layout, isLoadingAgents: isLoadingAgents, isSelected: isSelected,
                  face: { AssigneeRowFace(row: $0, size: $1) }, onPick: onPick)
    }
}
#endif

private enum AssigneeEditorTextStyle { case body, caption1, caption2 }

private extension View {
    /// The Mac's text follows View ▸ Bigger (ADEV-406); iOS's rows use its type styles.
    @ViewBuilder
    func assigneeEditorFont(_ size: CGFloat, style: AssigneeEditorTextStyle,
                            weight: Font.Weight = .regular) -> some View {
        #if os(macOS)
        macFont(.system(size: size, weight: weight))
        #else
        if weight == .regular {
            switch style {
            case .body: font(Theme.Typography.body())
            case .caption1: font(Theme.Typography.caption1())
            case .caption2: font(Theme.Typography.caption2())
            }
        } else {
            font(.system(size: size, weight: weight))
        }
        #endif
    }

    /// A pointing hand on hover, on the Mac.
    @ViewBuilder
    func assigneeEditorPointingHand() -> some View {
        #if os(macOS)
        macPointingHand()
        #else
        self
        #endif
    }
}
