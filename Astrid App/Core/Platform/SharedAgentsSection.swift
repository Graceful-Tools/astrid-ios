//  SharedAgentsSection.swift
//  The agents everybody shares, added to a list or a project or taken out (ADEV-1685). One section for
//  both settings on iPhone, iPad and Mac; it was written once for each platform, and only for a list.
//  Who is in, and how a change is made, is the tab's. Somebody's own agent is `YourAgentsSection`'s.

import Combine
import SwiftUI

/// The agents on offer, read by the tab, because the section draws nothing until they are known.
@MainActor
final class SharedAgentsModel: ObservableObject {
    @Published private(set) var agents: [User] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isGitHubConnected = false

    func load() async {
        isLoading = true
        agents = ListMembershipActions.shared(await ListMembershipActions.availableAgents())
        isLoading = false
        isGitHubConnected = (try? await RemoteResourceService.shared.getGitHubStatus())?.isGitHubConnected ?? false
    }
}

/// What an agent's row offers.
enum SharedAgentSeat: Equatable {
    case absent, here
    /// On this list because it is in the project, so it is taken out there.
    case throughProject

    /// On a list: in the project it comes from, on the list itself, or not here.
    static func on(roster: ProjectPeople.Roster?, email: String?, isMember: Bool) -> SharedAgentSeat {
        if let email, !email.isEmpty, roster?.fromProject.contains(where: { $0.user?.email == email }) == true {
            return .throughProject
        }
        return isMember ? .here : .absent
    }
}

struct SharedAgentsSection: View {
    let subject: SettingsSubject
    @ObservedObject var model: SharedAgentsModel
    let seat: (User) -> SharedAgentSeat
    let isBusy: (User) -> Bool
    let add: (User) -> Void
    let remove: (User) -> Void
    @ThemedPalette private var palette

    var body: some View {
        if let titleKey = subject.titleKey(ofPart: ListSettingsLayout.PartId.sharedAgents) {
            if !model.agents.isEmpty {
                SettingsGroup(title: NSLocalizedString(titleKey, comment: ""), systemImage: "cpu",
                              note: model.isGitHubConnected ? nil
                                  : NSLocalizedString("lists.connect_github_description", comment: "")) {
                    ForEach(model.agents) { row($0) }
                }
            } else if !model.isLoading, case .list = subject {
                SettingsGroup(title: NSLocalizedString(titleKey, comment: ""), systemImage: "cpu") {
                    Text(NSLocalizedString("lists.no_ai_agents_hint", comment: ""))
                        .font(Theme.Typography.caption1()).foregroundStyle(palette.textMuted)
                }
            }
        }
    }

    private func row(_ agent: User) -> some View {
        HStack(spacing: Theme.spacing12) {
            CachedAsyncImage(url: agent.cachedImageURL.flatMap { URL(string: $0) }) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Circle().fill(palette.agentBubble)
                    .overlay { Image(systemName: "cpu").foregroundStyle(palette.agentInk) }
            }
            .frame(width: Theme.spacing32, height: Theme.spacing32)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: .zero) {
                Text(verbatim: agent.displayName).foregroundStyle(palette.textPrimary)
                Text(NSLocalizedString(Self.descriptionKey(type: agent.aiAgentType, codes: model.isGitHubConnected),
                                       comment: ""))
                    .font(Theme.Typography.caption2()).foregroundStyle(palette.textMuted).lineLimit(2)
            }
            Spacer(minLength: 0)
            control(agent)
        }
    }

    @ViewBuilder private func control(_ agent: User) -> some View {
        switch seat(agent) {
        case .throughProject:
            Text(NSLocalizedString("project_people.agent_here_through_project", comment: ""))
                .font(Theme.Typography.caption2()).foregroundStyle(palette.textSecondary)
        case .here:
            Button(NSLocalizedString("actions.remove", comment: ""), role: .destructive) { remove(agent) }
                .buttonStyle(.bordered).controlSize(.small).disabled(isBusy(agent))
                .accessibilityIdentifier("sharedAgents.\(agent.id).remove")
        case .absent:
            Button(NSLocalizedString("actions.add", comment: "")) { add(agent) }
                .buttonStyle(.bordered).controlSize(.small).disabled(isBusy(agent))
                .accessibilityIdentifier("sharedAgents.\(agent.id).add")
        }
    }

    /// What the agent does here. `codes` once GitHub is connected.
    static func descriptionKey(type: String?, codes: Bool) -> String {
        switch type {
        case "claude_agent": return codes ? "lists.claude_coding_description" : "lists.claude_task_description"
        case "openai_agent": return codes ? "lists.openai_coding_description" : "lists.openai_task_description"
        case "gemini_agent": return codes ? "lists.gemini_coding_description" : "lists.gemini_task_description"
        default: return "lists.default_agent_description"
        }
    }
}
