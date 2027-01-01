import AstridCore
import SwiftUI

// MARK: - Shared Types (used by ChatInputView, CommentSection, QuickAddTaskView, InlineTextAreaEditor)

/// Unified autocomplete item for @mentions, #lists, and !tasks
struct AutocompleteItem: Identifiable {
    let id: String
    let type: AutocompleteType
    let label: String
    let secondaryLabel: String?
    let image: String?
    let isAIAgent: Bool
    let isShared: Bool
    let privacy: String?
    let completed: Bool

    enum AutocompleteType {
        case mention, list, task
    }

    var triggerChar: String {
        switch type {
        case .mention: return "@"
        case .list: return "#"
        case .task: return "!"
        }
    }

    var icon: String {
        switch type {
        case .mention: return isAIAgent ? "sparkles" : "person.circle"
        case .list: return "list.bullet"
        case .task: return completed ? "checkmark.circle.fill" : "circle"
        }
    }

    /// The icon's colour in a theme — an agent mention reads the palette's agent ink (ADEV-165).
    func iconColor(in palette: AstridTokens.Palette) -> Color {
        switch type {
        case .mention: return isAIAgent ? palette.agentInk : Theme.accent
        case .list: return .green
        case .task: return completed ? .green : Theme.textMuted
        }
    }
}

/// Tracks inserted references so we can reconstruct @[Name](id) on send
struct InsertedReference {
    let id: String
    let type: AutocompleteItem.AutocompleteType
    let displayText: String  // e.g. "@Astrid", "#Career", "!Buy milk"
}

// MARK: - Trigger Detection

/// Detect @, #, or ! triggers in text. Returns (type, position, searchQuery) or nil.
///
/// astrid-core's `mentionTrigger` (AITD-657), the rule web and Windows share: the sigil nearest the
/// end, at the start or after whitespace, with no whitespace after it. Each sigil is judged on its
/// last occurrence alone, so `"@jo@b"` opens nothing. The core answers a UTF-16 offset; it is
/// mapped back to a `String.Index` here so callers keep indexing by Character.
func detectAutocompleteTrigger(in text: String) -> (type: AutocompleteItem.AutocompleteType, position: String.Index, search: String)? {
    guard let hit = try? CoreRules.mentionTrigger(text: text),
          let position = hit.utf16Index(in: text) else { return nil }
    let type: AutocompleteItem.AutocompleteType
    switch hit.kind {
    case .mention: type = .mention
    case .list: type = .list
    case .task: type = .task
    }
    return (type, position, hit.query)
}

// MARK: - Candidates

/// The popup's rows for a trigger — astrid-core's `mentionCandidates` through `MentionSuggestions`
/// (ADEV-1046), the one answer every iOS and Mac composer draws. Who, which and in what order is
/// the core's; this adds only what a row looks like (avatar, list image, sharing flags).
///
/// - task: the task being commented on; nil for a chat or quick add, which then stand for
///   `listId`'s list (or every cached list).
/// - listId: the list open on screen.
/// - extraAgents: agents the composer already holds beyond the cache.
func mentionAutocompleteItems(for type: AutocompleteItem.AutocompleteType, search: String,
                       task: Task? = nil, listId: String? = nil,
                       extraAgents: [User] = []) -> [AutocompleteItem] {
    let lists = ListService.shared.lists
    let members = listId.flatMap { ListMemberService.shared.membersByList[$0] } ?? []
    let agents = AIAgentCache.known + extraAgents
    let kind: MentionCandidate.Kind
    switch type {
    case .mention: kind = .mention
    case .list: kind = .list
    case .task: kind = .task
    }
    let rows = MentionSuggestions.rows(kind: kind, query: search, task: task, listId: listId,
                                       members: members, tasks: TaskService.shared.tasks,
                                       lists: lists, projects: ProjectService.shared.projects,
                                       rosters: ProjectPeopleService.shared.rosters,
                                       agents: agents, me: AuthManager.shared.userId)
    return rows.map { row in
        switch row.kind {
        case .mention:
            return AutocompleteItem(
                id: row.id, type: .mention, label: row.label, secondaryLabel: row.secondary,
                image: knownUser(row.id, agents: agents, members: members, lists: lists, task: task)?.image,
                isAIAgent: row.isAgent, isShared: false, privacy: nil, completed: false)
        case .list:
            let list = lists.first(where: { $0.id == row.id })
            return AutocompleteItem(
                id: row.id, type: .list, label: row.label, secondaryLabel: row.secondary,
                image: list?.imageUrl, isAIAgent: false,
                isShared: list?.privacy == .SHARED || list?.privacy == .PUBLIC,
                privacy: list?.privacy?.rawValue, completed: false)
        case .task:
            return AutocompleteItem(
                id: row.id, type: .task, label: row.label, secondaryLabel: row.secondary,
                image: nil, isAIAgent: false, isShared: false, privacy: nil, completed: row.completed)
        }
    }
}

/// The cached record of someone the core offered, for their avatar.
private func knownUser(_ id: String, agents: [User], members: [ListMember], lists: [TaskList], task: Task?) -> User? {
    if let agent = agents.first(where: { $0.id == id }) { return agent }
    if let creator = task?.creator, creator.id == id { return creator }
    if let assignee = task?.assignee, assignee.id == id { return assignee }
    if let member = members.first(where: { $0.userId == id })?.user { return member }
    for list in lists {
        if let owner = list.owner, owner.id == id { return owner }
        if let user = list.listMembers?.first(where: { $0.userId == id })?.user { return user }
    }
    // On a list through its project only (ADEV-1692).
    for project in ProjectService.shared.projects {
        if let owner = project.owner, owner.id == id { return owner }
        if let user = project.members?.first(where: { $0.userId == id })?.user { return user }
    }
    for roster in ProjectPeopleService.shared.rosters.values {
        if let user = roster.fromProject.first(where: { $0.userId == id })?.user { return user }
    }
    return nil
}

/// The references still present in `text`. Run on every keystroke: a reference whose text was
/// deleted or edited is dropped, so the send never links words the user has since changed. One
/// home for the three editors that inlined it (AITD-538).
func pruneReferences(_ references: [InsertedReference], to text: String) -> [InsertedReference] {
    references.filter { text.contains($0.displayText) }
}

/// Reconstruct @[Name](id) from display text using tracked references
func reconstructReferencesInText(_ text: String, references: [InsertedReference]) -> String {
    var result = text
    let sorted = references.sorted { $0.displayText.count > $1.displayText.count }
    for ref in sorted {
        guard let trigger = ref.displayText.first else { continue }
        // The SHARED markup (Core/Tasks/ReferenceMarkup) — the Mac inserts the same (D23).
        let fullRef = ReferenceMarkup.reference(trigger: trigger, name: String(ref.displayText.dropFirst()), id: ref.id)
        if let range = result.range(of: ref.displayText) {
            result = result.replacingCharacters(in: range, with: fullRef)
        }
    }
    return result
}

/// Build colored AttributedString from tracked references
func coloredAttributedString(text: String, references: [InsertedReference], defaultColor: Color) -> AttributedString {
    let displayText = text.isEmpty ? " " : text
    guard !references.isEmpty else {
        var plain = AttributedString(displayText)
        plain.foregroundColor = defaultColor
        plain.font = Theme.Typography.body()
        return plain
    }

    var result = AttributedString()
    var remaining = displayText[displayText.startIndex...]

    let sortedRefs = references.compactMap { ref -> (ref: InsertedReference, range: Range<String.Index>)? in
        guard let range = displayText.range(of: ref.displayText) else { return nil }
        return (ref, range)
    }.sorted { $0.range.lowerBound < $1.range.lowerBound }

    for (ref, range) in sortedRefs {
        guard range.lowerBound >= remaining.startIndex else { continue }
        if remaining.startIndex < range.lowerBound {
            var plain = AttributedString(remaining[remaining.startIndex..<range.lowerBound])
            plain.foregroundColor = defaultColor
            plain.font = Theme.Typography.body()
            result += plain
        }
        let color: Color = switch ref.type {
        case .mention: .blue
        case .list: .green
        case .task: .orange
        }
        var colored = AttributedString(ref.displayText)
        colored.foregroundColor = color
        colored.font = Theme.Typography.body()
        result += colored
        remaining = displayText[range.upperBound...]
    }

    if !remaining.isEmpty {
        var plain = AttributedString(remaining)
        plain.foregroundColor = defaultColor
        plain.font = Theme.Typography.body()
        result += plain
    }
    return result
}

// MARK: - Autocomplete Popup View

/// Reusable autocomplete popup for @mentions, #lists, !tasks
struct AutocompletePopupView: View {
    @ThemedPalette private var palette
    let items: [AutocompleteItem]
    let activeTrigger: AutocompleteItem.AutocompleteType?
    let textColor: Color
    let mutedColor: Color
    let backgroundColor: Color
    let borderColor: Color
    let onSelect: (AutocompleteItem) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(headerText)
                    .font(Theme.Typography.caption2())
                    .fontWeight(.semibold)
                    .foregroundColor(mutedColor)
                    .textCase(.uppercase)
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(mutedColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing4)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        Button { onSelect(item) } label: {
                            HStack(spacing: Theme.spacing8) {
                                autocompleteItemIcon(item)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.label)
                                        .font(Theme.Typography.body())
                                        .foregroundColor(textColor)
                                        .lineLimit(1)
                                    if let secondary = item.secondaryLabel {
                                        Text(secondary)
                                            .font(Theme.Typography.caption2())
                                            .foregroundColor(mutedColor)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if item.isAIAgent {
                                    Text(NSLocalizedString("mac.ai", comment: "AI"))
                                        .font(Theme.Typography.caption2())
                                        .foregroundColor(palette.agentInk)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.agentBubble)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                if item.type == .task && item.completed {
                                    Text(NSLocalizedString("tasks.completed", comment: ""))
                                        .font(Theme.Typography.caption2())
                                        .foregroundColor(.green)
                                }
                            }
                            .padding(.horizontal, Theme.spacing8)
                            .padding(.vertical, Theme.spacing8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .background(backgroundColor)
        .cornerRadius(Theme.radiusSmall)
        .shadow(radius: 2)
        .padding(.horizontal, Theme.spacing4)
    }

    private var headerText: String {
        switch activeTrigger {
        case .mention: return NSLocalizedString("autocomplete.people", comment: "People")
        case .list: return NSLocalizedString("navigation.lists", comment: "Lists")
        case .task: return NSLocalizedString("tasks.tasks", comment: "Tasks")
        case .none: return ""
        }
    }

    /// Resolve image URL — handles relative paths and SVG→PNG conversion
    private func resolvedImageURL(_ path: String?) -> URL? {
        guard let path = path, !path.isEmpty else { return nil }
        var resolved = path
        if resolved.hasSuffix(".svg") {
            resolved = resolved.replacingOccurrences(of: ".svg", with: ".png")
        }
        if !resolved.hasPrefix("http") {
            let baseURL = Constants.API.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return URL(string: baseURL + resolved)
        }
        return URL(string: resolved)
    }

    /// Icon view — uses actual image for agents/lists, falls back to SF Symbol
    @ViewBuilder
    private func autocompleteItemIcon(_ item: AutocompleteItem) -> some View {
        if let url = resolvedImageURL(item.image) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let img):
                    img.resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .clipShape(Circle())
                default:
                    fallbackIcon(item)
                }
            }
            .frame(width: 24, height: 24)
        } else {
            fallbackIcon(item)
        }
    }

    private func fallbackIcon(_ item: AutocompleteItem) -> some View {
        ZStack {
            Circle()
                .fill(item.iconColor(in: palette).opacity(0.15))
                .frame(width: 24, height: 24)
            Image(systemName: item.icon)
                .font(.system(size: 11))
                .foregroundColor(item.iconColor(in: palette))
        }
    }
}
