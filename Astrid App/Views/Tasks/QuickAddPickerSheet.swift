//  QuickAddPickerSheet.swift
//  The priority and assignee picker quick add opens from its checkbox, moved out of
//  QuickAddTaskView so that file stays under its size ceiling (AITD-491).

import SwiftUI

// MARK: - Quick Add Picker Sheet

/// Sheet for selecting priority and assignee when adding a task
struct QuickAddPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authManager: AuthManager

    @Binding var selectedPriority: Task.Priority
    @Binding var selectedAssigneeId: String?
    let availableMembers: [User]
    let colorScheme: ColorScheme
    @ThemedPalette private var palette
    var listIds: [String]? = nil
    /// A project's lists, for the List row (ADEV-927): the core's choices when it offers the row
    /// (`ProjectViewRule.NewTask.listRow`, ADEV-933); empty outside a project or when not offered.
    var listChoices: [TaskList] = []
    /// The list the task is going to, which the picker shows.
    var chosenListId: String? = nil
    var onChooseList: ((String) -> Void)? = nil

    @State private var aiAgents: [User] = []
    @State private var isLoadingAgents = false

    private let priorities: [Task.Priority] = [.none, .low, .medium, .high]

    /// A board that refuses a priority (AITD-491) is not offered one: the new task would drop it.
    private var offersPriority: Bool {
        TaskCapabilities.allows(.priority, listIds: listIds ?? [], lists: ListService.shared.lists)
    }

    // Combine available members with AI agents
    private var allMembers: [User] {
        var memberMap: [String: User] = [:]
        // Add AI agents first
        for agent in aiAgents {
            memberMap[agent.id] = agent
        }
        // Add available members (won't overwrite AI agents)
        for member in availableMembers {
            if memberMap[member.id] == nil {
                memberMap[member.id] = member
            }
        }
        // Sort: AI agents first, then current user, then alphabetically
        return Array(memberMap.values).sorted { u1, u2 in
            let u1IsAI = u1.isAIAgent == true
            let u2IsAI = u2.isAIAgent == true
            if u1IsAI && !u2IsAI { return true }
            if !u1IsAI && u2IsAI { return false }
            if let currentUser = authManager.currentUser {
                if u1.id == currentUser.id { return true }
                if u2.id == currentUser.id { return false }
            }
            return (u1.name ?? u1.email ?? "") < (u2.name ?? u2.email ?? "")
        }
    }

    /// The rows drawn, in order (ADEV-927): List, Who, Priority, as the task details mark them.
    private var rows: [QuickAddSheetRows.Row] {
        QuickAddSheetRows.rows(
            offersList: !listChoices.isEmpty && onChooseList != nil,
            offersWho: authManager.isAuthenticated,
            offersPriority: offersPriority)
    }

    var body: some View {
        // Use VStack instead of ScrollView to allow swipe-down-to-dismiss gesture; the Who list
        // scrolls inside its own row.
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                rowView(row)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.spacing16)
        .padding(.top, Theme.spacing8)
        .task {
            // Fetch AI agents when sheet appears
            await fetchAIAgents()
        }
    }

    /// One row the way the task details draw it: the field's mark on the left, its choices to the
    /// right (`TwoColumnRow`, the details' own component).
    @ViewBuilder
    private func rowView(_ row: QuickAddSheetRows.Row) -> some View {
        switch row {
        case .list:
            if let onChooseList {
                TwoColumnRow(label: NSLocalizedString("lists.list", comment: ""),
                             icon: row.mark.symbolName, glyph: row.mark.glyphText) {
                    listPicker(onChooseList)
                }
            }
        case .who:
            TwoColumnRow(label: NSLocalizedString("tasks.assignee", comment: ""),
                         icon: row.mark.symbolName, glyph: row.mark.glyphText, alignment: .top) {
                assigneeList
            }
        case .priority:
            TwoColumnRow(label: NSLocalizedString("tasks.priority", comment: ""),
                         icon: row.mark.symbolName, glyph: row.mark.glyphText) {
                HStack(spacing: Theme.spacing12) {
                    ForEach(priorities, id: \.self) { priority in
                        QuickAddPriorityButton(
                            priority: priority,
                            isSelected: selectedPriority == priority,
                            colorScheme: colorScheme
                        ) {
                            let impact = UIImpactFeedbackGenerator(style: .light)
                            impact.impactOccurred()
                            selectedPriority = priority
                            dismiss()
                        }
                    }
                }
            }
        }
    }

    /// Who: unassigned, then the members and agents. Scrolls for a large team.
    private var assigneeList: some View {
        ScrollView {
            VStack(spacing: Theme.spacing8) {
                // Unassigned option
                AssigneeOptionButton(
                    user: nil,
                    isSelected: selectedAssigneeId == nil,
                    isCurrentUser: false,
                    colorScheme: colorScheme
                ) {
                    let impact = UIImpactFeedbackGenerator(style: .light)
                    impact.impactOccurred()
                    selectedAssigneeId = nil
                    dismiss()
                }

                // Member options (including AI agents)
                ForEach(allMembers) { member in
                    AssigneeOptionButton(
                        user: member,
                        isSelected: selectedAssigneeId == member.id,
                        isCurrentUser: member.id == authManager.currentUser?.id,
                        isAIAgent: member.isAIAgent == true,
                        colorScheme: colorScheme
                    ) {
                        let impact = UIImpactFeedbackGenerator(style: .light)
                        impact.impactOccurred()
                        selectedAssigneeId = member.id
                        dismiss()
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The List row's menu: the project's lists, on the one the task is going to. Choosing one
    /// keeps the sheet open — that list's own priority and assignee defaults come in below it.
    ///
    /// A `Menu` with its own label rather than a `.menu` Picker: the system picker sizes itself to
    /// the name and wrapped "Astrid iOS To-do" onto two lines (ADEV-927). This label fills the row,
    /// keeps the name on one line, and puts the chevron at the row's right edge.
    private func listPicker(_ onChoose: @escaping (String) -> Void) -> some View {
        let selectedId = chosenListId ?? listChoices.first?.id ?? ""
        let selected = listChoices.first { $0.id == selectedId }
        return Menu {
            Picker(selection: Binding(
                get: { selectedId },
                set: { id in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onChoose(id)
                }
            )) {
                ForEach(listChoices) { list in
                    Text(verbatim: list.name).tag(list.id)
                }
            } label: {
                Text(NSLocalizedString("lists.list", comment: ""))
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Theme.spacing8) {
                if let selected {
                    ListImageView(list: selected)
                }
                Text(verbatim: selected?.name ?? "")
                    .font(Theme.Typography.body())
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Theme.spacing8)
                Image(systemName: "chevron.up.chevron.down")
                    .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(NSLocalizedString("lists.list", comment: "")))
        .accessibilityValue(Text(verbatim: selected?.name ?? ""))
        .accessibilityIdentifier("quickAdd.listPicker")
    }

    private func fetchAIAgents() async {
        guard !isLoadingAgents else { return }
        isLoadingAgents = true

        // Try to load from cache first for instant display
        if let cachedAgents = AIAgentCache.shared.load() {
            await MainActor.run {
                self.aiAgents = cachedAgents
            }
        }

        // Then try to fetch fresh data from API
        do {
            let users = try await RemoteResourceService.shared.searchUsersWithAIAgents(
                query: "",
                taskId: nil,
                listIds: listIds
            )
            let agents = users.filter { $0.isAIAgent == true }
            await MainActor.run {
                self.aiAgents = agents
                self.isLoadingAgents = false
            }
            // Cache for offline use
            AIAgentCache.shared.save(agents)
        } catch {
            AppLog.debug("❌ [QuickAddPickerSheet] Failed to fetch AI agents: \(error)")
            await MainActor.run {
                // Keep cached agents if we have them, otherwise aiAgents stays as loaded from cache
                self.isLoadingAgents = false
            }
        }
    }
}

// MARK: - Quick Add Priority Button (matches task details design)

private struct QuickAddPriorityButton: View {
    let priority: Task.Priority
    let isSelected: Bool
    let colorScheme: ColorScheme
    @ThemedPalette private var palette
    let action: () -> Void

    private var priorityColor: Color {
        switch priority {
        case .none: return Theme.priorityNone
        case .low: return Theme.priorityLow
        case .medium: return Theme.priorityMedium
        case .high: return Theme.priorityHigh
        }
    }

    /// Symbol matching mobile web design
    private var symbol: String {
        switch priority {
        case .none: return "○"   // Circle (U+25CB)
        case .low: return "!"
        case .medium: return "!!"
        case .high: return "!!!"
        }
    }

    var body: some View {
        Button(action: action) {
            Text(symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 48, height: 44)
                .foregroundColor(isSelected ? .white : priorityColor)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusSmall)
                        .fill(isSelected ? priorityColor : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusSmall)
                        .stroke(priorityColor, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Assignee Option Button

private struct AssigneeOptionButton: View {
    let user: User?
    let isSelected: Bool
    let isCurrentUser: Bool
    var isAIAgent: Bool = false
    let colorScheme: ColorScheme
    @ThemedPalette private var palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing12) {
                // Avatar or icon
                if let user = user {
                    CachedAsyncImage(url: user.image.flatMap { URL(string: $0) }) { image in
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } placeholder: {
                        ZStack {
                            Circle()
                                .fill(Theme.accent)
                            Text(user.name?.prefix(1).uppercased() ?? user.email?.prefix(1).uppercased() ?? "?")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.accentText)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())
                } else {
                    ZStack {
                        Circle()
                            .fill(palette.bgSecondary)
                            .frame(width: 36, height: 36)
                        Image(systemName: "person.slash")
                            .font(.system(size: 16))
                            .foregroundColor(palette.textMuted)
                    }
                }

                // Name and subtitle
                VStack(alignment: .leading, spacing: 2) {
                    Text(user?.displayName ?? NSLocalizedString("assignee.unassigned", comment: ""))
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textPrimary)

                    if isCurrentUser {
                        Text(NSLocalizedString("assignee.you", comment: ""))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(palette.textMuted)
                    } else if user?.isAIAgent == true {
                        Text(NSLocalizedString("profile.ai_agent", comment: ""))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(palette.textMuted)
                    }
                }

                Spacer()

                // Checkmark
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundColor(Theme.accent)
                        .font(.system(size: 16, weight: .semibold))
                }
            }
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusMedium)
                    .fill(isSelected
                          ? (palette.bgSecondary)
                          : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusMedium)
                    .stroke(isSelected ? Theme.accent : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
