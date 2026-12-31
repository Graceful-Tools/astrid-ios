import SwiftUI
import Contacts

/// Membership tab for list settings
struct ListMembershipTab: View {
    @ThemedPalette private var palette

    let list: TaskList
    let onUpdate: (TaskList) -> Void
    @Binding var removedMemberEmails: Set<String>
    /// Start the ordinary leave flow — the parent confirms, then calls the service.
    var onLeave: (() -> Void)?
    /// The list is ALREADY gone: ownership was handed over and the membership went with it
    /// (AITD-392). Distinct from `onLeave`, which only opens a confirmation — by the time this
    /// fires the server call has happened and there is nothing left to confirm.
    var onListRelinquished: (() -> Void)?

    @State private var showingAddMember = false
    @State private var isProcessing = false
    @State private var errorMessage: String?

    // AI Agents state - now stores full User objects with profile photos
    @StateObject private var ownAgents = CustomAgentsModel()
    @StateObject private var projectPeople = ProjectPeopleService.shared
    @State private var availableAiAgents: [User] = []
    @State private var loadingAiProviders = false
    @State private var removingAgents = Set<String>()
    @State private var showingShareList = false
    @State private var isGitHubConnected = false

    // Transfer Ownership & Leave (AITD-392). `.unavailable` is the starting state on purpose:
    // astrid-web deploys by hand, so a build can meet a server with no such route, and the
    // honest "do it on the web app" line is better than a control that cannot work.
    @State private var transferAvailability: ListOwnershipTransfer.Availability = .unavailable
    @State private var successorId = ""
    @State private var confirmingTransfer = false
    @State private var isTransferring = false

    private let listService = ListService.shared
    private let memberService = ListMemberService.shared
    private let apiClient = RemoteResourceService.shared

    /// Check if current user can edit settings (is owner or admin).
    /// Mirrors web's `canUserManageList` — only consults `listMembers`.
    /// The SHARED rule (task da56d096) — this was one of three hand-rolled copies, and
    /// the Mac one disagreed with it.
    private var canEditSettings: Bool {
        ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId)
    }

    /// Invites, roles and removals. Not on a GitHub board, whose roster is GitHub's (AITD-491).
    /// In a project the core's roster says, because a project's owner and admins count (ADEV-1583).
    private var canManageMembers: Bool {
        roster?.canAddToList ?? ListPermissions.canManageMembers(list, userId: AuthManager.shared.userId)
    }

    /// Who is here through the project and who is on this list only, or nil outside a project.
    private var roster: ProjectPeople.Roster? { projectPeople.roster(for: list) }

    private var leaveOption: ListMembershipRoster.LeaveOption {
        ListMembershipRoster.leaveOption(for: list, userId: AuthManager.shared.userId, roster: roster)
    }

    /// The Add sheet's second choice, for those who may add to the project.
    private var wholeProject: AddMemberSheet.WholeProject? {
        guard let roster, roster.canAddToProject, let name = roster.projectName,
              let projectId = list.projectId else { return nil }
        return .init(name: name) { email, role in
            _Concurrency.Task { await projectPeople.add(email: email, role: role, to: projectId, from: list.id) }
        }
    }

    /// Invitations nobody has accepted yet.
    ///
    /// The SHARED rule (AITD-388). It lived here as a private copy, which is why the Mac — having
    /// no copy — showed pending invitations as though they were full members.
    private var pendingInvitations: [ListInvite] {
        ListMembershipRoster.pendingInvitations(in: list)
    }

    @State private var showingLoginSheet = false

    var body: some View {
        // For local-only users, show sign-in CTA instead of member management
        if AuthManager.shared.isLocalOnlyMode {
            localUserMembershipView
        } else {
            membershipForm
        }
    }

    // MARK: - Local User View

    private var localUserMembershipView: some View {
        Form {
            Section {
                VStack(spacing: Theme.spacing16) {
                    Image(systemName: "person.2.circle")
                        .font(.system(size: 48))
                        .foregroundColor(palette.textSecondary)

                    Text(NSLocalizedString("membership.requires_account", comment: "List sharing requires an account"))
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textPrimary)
                        .multilineTextAlignment(.center)

                    Text(NSLocalizedString("membership.requires_account_description", comment: "Sign in to invite collaborators and share lists with others."))
                        .font(Theme.Typography.caption1())
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)

                    Button {
                        showingLoginSheet = true
                    } label: {
                        Text(NSLocalizedString("membership.sign_in_to_share", comment: "Sign in to share lists"))
                            .font(Theme.Typography.body().weight(.semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.spacing12)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, Theme.spacing16)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.bgPrimary)
        .sheet(isPresented: $showingLoginSheet) {
            NavigationStack {
                LoginView()
            }
        }
    }

    // MARK: - Pending Invitations

    /// Invited to this list and not joined yet: under the members, or under the two groups.
    private var pendingInvitationRows: some View {
        ForEach(pendingInvitations) { invitation in
            HStack(spacing: Theme.spacing12) {
                Circle()
                    .fill(palette.bgTertiary)
                    .frame(width: 32, height: 32)
                    .overlay {
                        Image(systemName: "envelope")
                            .font(.system(size: 14))
                            .foregroundColor(palette.textMuted)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(invitation.email)
                        .font(Theme.Typography.body())
                        .foregroundColor(palette.textPrimary)
                    HStack(spacing: 4) {
                        Text(NSLocalizedString("lists.pending", comment: "Pending"))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(.orange)
                        Text("·")
                            .foregroundColor(palette.textSecondary)
                        Text(invitation.role == "admin" ? NSLocalizedString("lists.admin_role", comment: "") : NSLocalizedString("lists.member_role", comment: ""))
                            .font(Theme.Typography.caption2())
                            .foregroundColor(palette.textSecondary)
                    }
                }

                Spacer()

                Button(role: .destructive) {
                    removeInvitation(invitationId: invitation.id, email: invitation.email)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.gray)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Regular Membership Form

    private var membershipForm: some View {
        Form {
            if let roster, let projectId = list.projectId {
                // In a project: its people and the list's own (ADEV-1583).
                ProjectPeopleGroups(list: list, projectId: projectId, roster: roster) {
                    _Concurrency.Task { _ = try? await listService.fetchLists() }
                }
                if canManageMembers && !pendingInvitations.isEmpty {
                    Section(NSLocalizedString("lists.pending_invitations", comment: "")) { pendingInvitationRows }
                }
            } else {
            // Members Section
            Section(NSLocalizedString("lists.members", comment: "")) {
                // Debug: log member data sources
                let _ = {
                    AppLog.debug("👥 [ListMembershipTab] Rendering members for list: \(list.id)")
                    AppLog.debug("  Owner: \(list.owner?.displayName ?? "nil") (id: \(list.owner?.id ?? "nil"))")
                    AppLog.debug("  listMembers: \(list.listMembers?.map { "userId: \($0.userId), role: \($0.role), user: \($0.user?.displayName ?? "nil")" } ?? ["nil"])")
                    AppLog.debug("  removedEmails: \(removedMemberEmails.map { AppLog.redact(email: $0) })")
                    AppLog.debug("  canEditSettings: \(canEditSettings)")
                }()
                // Owner
                if let owner = list.owner {
                    ZStack(alignment: .leading) {
                        NavigationLink(destination: UserProfileView(userId: owner.id)) {
                            EmptyView()
                        }
                        .opacity(0)

                        HStack(spacing: Theme.spacing12) {
                            CachedAsyncImage(url: owner.cachedImageURL.flatMap { URL(string: $0) }) { image in
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } placeholder: {
                                InitialsAvatar(initials: owner.initials, shape: Circle(), font: Theme.Typography.caption1())
                            }
                            .frame(width: 32, height: 32)
                            .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Text(owner.displayName)
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textPrimary)
                                Text(owner.email ?? NSLocalizedString("profile.no_email", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textSecondary)
                            }

                            Spacer()

                            Text(NSLocalizedString("lists.owner", comment: ""))
                                .font(Theme.Typography.caption1())
                                .foregroundColor(palette.textMuted)
                        }
                    }
                }

                // The roster comes from `listMembers` ONLY (ASTRID.md §8 row 3). Two legacy
                // fallback blocks used to render `admins` / `members` here when `listMembers`
                // happened to be empty, which meant the tab could show a different roster than
                // web depending on which array was populated (AITD-316).

                // ListMembers (from new listMembers table with roles, exclude owner to prevent duplicate)
                if let listMembers = list.listMembers, !listMembers.isEmpty {
                    ForEach(listMembers.filter { $0.user?.id != list.owner?.id }) { listMember in
                        if let user = listMember.user {
                            ZStack(alignment: .leading) {
                                NavigationLink(destination: UserProfileView(userId: user.id)) {
                                    EmptyView()
                                }
                                .opacity(0)

                                HStack(spacing: Theme.spacing12) {
                                    CachedAsyncImage(url: user.cachedImageURL.flatMap { URL(string: $0) }) { image in
                                        image
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                    } placeholder: {
                                        InitialsAvatar(initials: user.initials, shape: Circle(), font: Theme.Typography.caption1())
                                    }
                                    .frame(width: 32, height: 32)
                                    .clipShape(Circle())

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(user.displayName)
                                            .font(Theme.Typography.body())
                                            .foregroundColor(palette.textPrimary)
                                        Text(user.email ?? NSLocalizedString("profile.no_email", comment: ""))
                                            .font(Theme.Typography.caption2())
                                            .foregroundColor(palette.textSecondary)
                                    }

                                    Spacer()

                                    if canManageMembers {
                                        Menu {
                                            Button {
                                                let newRole = listMember.role == "admin" ? "member" : "admin"
                                                changeRole(userId: user.id, currentRole: listMember.role, newRole: newRole)
                                            } label: {
                                                if listMember.role == "admin" {
                                                    Label(NSLocalizedString("lists.make_member", comment: ""), systemImage: "person")
                                                } else {
                                                    Label(NSLocalizedString("lists.make_admin", comment: ""), systemImage: "star")
                                                }
                                            }

                                            Button(role: .destructive) {
                                                removeMember(userId: user.id, email: user.email ?? "")
                                            } label: {
                                                Label(NSLocalizedString("lists.remove", comment: ""), systemImage: "trash")
                                            }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Text(listMember.role == "admin" ? NSLocalizedString("lists.admin_role", comment: "") : NSLocalizedString("lists.member_role", comment: ""))
                                                    .font(Theme.Typography.caption1())
                                                    .foregroundColor(palette.textMuted)

                                                Image(systemName: "ellipsis")
                                                    .rotationEffect(.degrees(90))
                                                    .font(.system(size: 16, weight: .semibold))
                                                    .foregroundColor(palette.textSecondary)
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Text(listMember.role == "admin" ? NSLocalizedString("lists.admin_role", comment: "") : NSLocalizedString("lists.member_role", comment: ""))
                                            .font(Theme.Typography.caption1())
                                            .foregroundColor(palette.textMuted)
                                    }
                                }
                            }
                        }
                    }
                }

                // Pending Invitations (only show to admins/owners)
                if canManageMembers && !pendingInvitations.isEmpty {
                    pendingInvitationRows
                }
            }
            }

            // Add Member Section - Only for admins/owners, and not on a GitHub board
            if canManageMembers {
                Section {
                    Button(action: { showingAddMember = true }) {
                        HStack {
                            Image(systemName: "person.badge.plus")
                                .foregroundColor(Theme.accent)
                            Text(NSLocalizedString("lists.add_member", comment: ""))
                                .foregroundColor(Theme.accent)
                        }
                    }
                    .accessibilityIdentifier("membership.addMember")
                }
            }

            // The person's own agents, whoever manages the list (ADEV-1382)
            YourAgentsSection(list: list, model: ownAgents) { agent in
                removedMemberEmails.remove(agent.email)
                _Concurrency.Task { _ = try? await listService.fetchLists() }
            }

            // Share List Section
            Section {
                Button(action: { showingShareList = true }) {
                    HStack {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundColor(Theme.accent)
                        Text(NSLocalizedString("lists.share_list", comment: ""))
                            .foregroundColor(Theme.accent)
                    }
                }
            } header: {
                Text(NSLocalizedString("actions.share", comment: ""))
            } footer: {
                Text(NSLocalizedString("lists.share_list_description", comment: ""))
                    .font(Theme.Typography.caption2())
                    .foregroundColor(palette.textSecondary)
            }

            // AI Agents Section - Only show if user can edit AND has AI agents available
            if canEditSettings && !availableAiAgents.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: Theme.spacing12) {
                        Text(NSLocalizedString("lists.available_agents", comment: ""))
                            .font(Theme.Typography.caption1())
                            .foregroundColor(palette.textSecondary)

                        if loadingAiProviders {
                            HStack {
                                ProgressView()
                                    .scaleEffect(0.8)
                                Text(NSLocalizedString("lists.loading_ai_agents", comment: ""))
                                    .font(Theme.Typography.caption2())
                                    .foregroundColor(palette.textMuted)
                            }
                        } else {
                            ForEach(availableAiAgents) { agent in
                                let agentDescription: String = {
                                    if isGitHubConnected {
                                        switch agent.aiAgentType {
                                        case "claude_agent":
                                            return NSLocalizedString("lists.claude_coding_description", comment: "")
                                        case "openai_agent":
                                            return NSLocalizedString("lists.openai_coding_description", comment: "")
                                        case "gemini_agent":
                                            return NSLocalizedString("lists.gemini_coding_description", comment: "")
                                        default:
                                            return NSLocalizedString("lists.default_agent_description", comment: "")
                                        }
                                    } else {
                                        switch agent.aiAgentType {
                                        case "claude_agent":
                                            return NSLocalizedString("lists.claude_task_description", comment: "")
                                        case "openai_agent":
                                            return NSLocalizedString("lists.openai_task_description", comment: "")
                                        case "gemini_agent":
                                            return NSLocalizedString("lists.gemini_task_description", comment: "")
                                        default:
                                            return NSLocalizedString("lists.default_agent_description", comment: "")
                                        }
                                    }
                                }()
                                let isMember = isAgentMember(agentEmail: agent.email)
                                let isRemoving = removingAgents.contains(agent.id)

                                HStack(spacing: Theme.spacing12) {
                                    // Agent Profile Photo - same style as member photos
                                    CachedAsyncImage(url: agent.cachedImageURL.flatMap { URL(string: $0) }) { image in
                                        image
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                    } placeholder: {
                                        ZStack {
                                            Circle()
                                                .fill(palette.agentBubble)
                                            Image(systemName: "cpu")
                                                .font(.system(size: 16))
                                                .foregroundColor(palette.agentInk)
                                        }
                                    }
                                    .frame(width: 40, height: 40)
                                    .clipShape(Circle())

                                    // Agent Info
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(agent.displayName)
                                            .font(Theme.Typography.body())
                                            .foregroundColor(palette.textPrimary)

                                        Text(agentDescription)
                                            .font(Theme.Typography.caption2())
                                            .foregroundColor(palette.textMuted)
                                            .lineLimit(2)
                                    }

                                    Spacer()

                                    // Add/Remove Button
                                    if isMember {
                                        Button(action: {
                                            removeCodingAgent(agent: agent)
                                        }) {
                                            Text(isRemoving ? NSLocalizedString("messages.deleting", comment: "") : NSLocalizedString("actions.remove", comment: ""))
                                                .font(Theme.Typography.caption1())
                                                .foregroundColor(.red)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(Color.red.opacity(0.1))
                                                .cornerRadius(6)
                                        }
                                        .disabled(isRemoving)
                                        .buttonStyle(.plain)
                                    } else {
                                        Button(action: {
                                            addCodingAgent(agent: agent)
                                        }) {
                                            Text(NSLocalizedString("actions.add", comment: ""))
                                                .font(Theme.Typography.caption1())
                                                .foregroundColor(Theme.accent)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(Theme.accent.opacity(0.1))
                                                .cornerRadius(6)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, Theme.spacing8)
                            }
                        }
                    }
                } header: {
                    HStack(spacing: 4) {
                        Image(systemName: "cpu")
                            .foregroundColor(palette.agentInk)
                        Text(isGitHubConnected ? NSLocalizedString("lists.ai_coding_agents", comment: "") : NSLocalizedString("lists.ai_agents", comment: ""))
                    }
                } footer: {
                    if !isGitHubConnected {
                        Text(NSLocalizedString("lists.connect_github_description", comment: ""))
                            .font(Theme.Typography.caption2())
                    }
                }
            }

            // Privacy Section - Only for admins/owners
            if canEditSettings {
                Section(NSLocalizedString("lists.list_privacy", comment: "")) {
                if list.privacy != .PUBLIC {
                    Button(action: {
                        var updated = list
                        updated.privacy = .PUBLIC
                        onUpdate(updated)
                    }) {
                        HStack {
                            Image(systemName: "globe")
                                .foregroundColor(.green)
                            Text(NSLocalizedString("lists.make_public", comment: ""))
                                .foregroundColor(.green)
                        }
                    }
                } else {
                    Button(action: {
                        var updated = list
                        updated.privacy = .SHARED
                        onUpdate(updated)
                    }) {
                        HStack {
                            Image(systemName: "lock")
                                .foregroundColor(.orange)
                            Text(NSLocalizedString("lists.make_private", comment: ""))
                                .foregroundColor(.orange)
                        }
                    }
                }

                // Privacy explanation
                if list.privacy == .PUBLIC {
                    Text(NSLocalizedString("lists.public_description", comment: ""))
                        .font(Theme.Typography.caption2())
                        .foregroundColor(palette.textSecondary)
                } else {
                    Text(NSLocalizedString("lists.private_description", comment: ""))
                        .font(Theme.Typography.caption2())
                        .foregroundColor(palette.textSecondary)
                }
            }
            }

            // What the leave control offers, from the SHARED rule rather than from whether the
            // parent happened to pass a closure (ASTRID.md §0 rule 8). This tab used to be handed
            // `onLeave` only for non-owners, so an owner saw nothing at all and there was nowhere
            // for Transfer Ownership to live.
            switch leaveOption {
            case .none:
                EmptyView()

            case .leaveProject:
                if let projectId = list.projectId {
                    Section {
                        LeaveProjectButton(list: list, projectId: projectId, projectName: roster?.projectName) {
                            onListRelinquished?()
                        }
                    }
                }

            case .leave:
                Section {
                    Button(role: .destructive, action: { onLeave?() }) {
                        HStack {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                            Text(NSLocalizedString("lists.leave_list", comment: "Leave List"))
                        }
                    }
                }

            case .transferOwnership:
                transferOwnershipSection
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.bgPrimary)
        .loadsOwnAgents(ownAgents, for: list)
        .task {
            await loadAiProviders()
        }
        .task(id: list.projectId) { await projectPeople.load(list) }
        .task(id: list.id) {
            // Only an OWNER is ever offered a transfer, and the endpoint answers 403 to anyone
            // else — probing for every member would buy a guaranteed rejection on every visit to
            // this tab. The roster already knows, so ask it first.
            guard leaveOption == .transferOwnership else { return }
            transferAvailability = await listService.ownershipTransferAvailability(listId: list.id)
        }
        .sheet(isPresented: $showingShareList) {
            ShareTargetView(list: list)
        }
        .sheet(isPresented: $showingAddMember) {
            AddMemberSheet(
                onAdd: { email, role in
                    addMember(email: email, role: role)
                },
                excludeListId: list.id,
                showRolePicker: true,
                autoDismiss: true,
                project: wholeProject
            )
            .keyboardAwareModal()
        }
    }

    // MARK: - Transfer Ownership & Leave (AITD-392)

    /// The owner's leave control. An owner cannot simply vanish — ownership is what `canDelete`
    /// keys on — so the list has to be handed to someone by name.
    ///
    /// Which of the four states shows is the server's answer to the eligibility probe, mapped by
    /// the shared `ListOwnershipTransfer`. The `.unavailable` branch is the one that matters for
    /// shipping: astrid-web deploys by hand, so this build can meet a server with no such route,
    /// and it then says exactly what it said before instead of offering a broken button.
    @ViewBuilder
    private var transferOwnershipSection: some View {
        switch transferAvailability {
        case .unavailable:
            Section {
                Text(NSLocalizedString("lists.owner_cannot_leave_yet", comment: ""))
                    .font(Theme.Typography.caption2())
                    .foregroundColor(palette.textSecondary)
            }

        case .notPermitted:
            // The server says this caller is not the owner, which outranks the local roster.
            EmptyView()

        case .noEligibleOwners:
            Section {
                Text(NSLocalizedString("lists.transfer_ownership_none", comment: ""))
                    .font(Theme.Typography.caption2())
                    .foregroundColor(palette.textSecondary)
            }

        case .available(let successors):
            Section {
                Picker(NSLocalizedString("lists.transfer_ownership_select", comment: ""),
                       selection: $successorId) {
                    ForEach(successors) { successor in
                        Text(successor.displayName).tag(successor.id)
                    }
                }

                Button(role: .destructive, action: { confirmingTransfer = true }) {
                    HStack {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                        Text(NSLocalizedString("lists.transfer_and_leave", comment: ""))
                    }
                }
                .disabled(successorId.isEmpty || isTransferring)
            } header: {
                Text(NSLocalizedString("lists.transfer_ownership", comment: ""))
            } footer: {
                Text(String(format: NSLocalizedString("lists.transfer_ownership_prompt",
                                                      comment: ""), list.name))
            }
            .onAppear {
                // Pre-select so the button is not disabled for no visible reason when there is
                // exactly one person it could go to.
                if successorId.isEmpty { successorId = successors[0].id }
            }
            .confirmationDialog(NSLocalizedString("lists.transfer_ownership", comment: ""),
                                isPresented: $confirmingTransfer, titleVisibility: .visible) {
                Button(NSLocalizedString("lists.transfer_and_leave", comment: ""),
                       role: .destructive, action: transferOwnership)
                Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
            } message: {
                Text(String(format: NSLocalizedString("lists.transfer_ownership_confirm",
                                                      comment: ""), list.name))
            }
        }
    }

    /// Hand the list over and leave it, in ONE call.
    ///
    /// Through `ListService` (ASTRID.md §0 rule 1), and deliberately NOT followed by a leave:
    /// the server moves ownership and drops the caller's membership in a single transaction, so
    /// a second call would act on a list this user is no longer a member of.
    ///
    /// `onLeave` is the same closure the ordinary Leave button uses — from here the outcome is
    /// identical, the list is gone.
    private func transferOwnership() {
        guard !successorId.isEmpty else { return }
        isTransferring = true
        _Concurrency.Task {
            do {
                try await ListMembershipActions.transferOwnership(listId: list.id, to: successorId)
                onListRelinquished?()
            } catch {
                isTransferring = false
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Member Management Functions

    private func addMember(email: String, role: String) {
        isProcessing = true

        // Optimistic FIRST — this used to sit behind the awaited add call, so the new row only
        // appeared once the network answered (task 33fc21fc).
        // `list` is this sheet's own snapshot; the service updates its rosters and the
        // ListService cache in parallel.
        let placeholderId = ListMemberOptimistic.newPlaceholderId()
        let placeholder = ListMemberOptimistic.placeholder(
            id: placeholderId, listId: list.id, email: email, role: role
        )
        let originalList = list
        onUpdate(ListMemberOptimistic.applyingAdd(list, member: placeholder))

        _Concurrency.Task {
            do {
                // Route through ListMemberService so the operation lands in
                // the pending-ops queue and syncs on reconnect if offline.
                let addedMember = try await ListMembershipActions.addMember(listId: list.id, email: email, role: role)

                // A real membership replaces the placeholder. An invitation or a
                // still-pending add leaves it in place as the pending row.
                let isStub = ListMemberOptimistic.isPlaceholder(addedMember.id)
                    || addedMember.id.hasPrefix("invite_")
                let confirmed: ListMember? = isStub ? nil : addedMember
                onUpdate(ListMemberOptimistic.reconcilingAdd(
                    ListMemberOptimistic.applyingAdd(originalList, member: placeholder),
                    placeholderId: placeholderId,
                    confirmed: confirmed
                ))

                // Server-confirmed list refresh (picks up newly-created member/invitation)
                _ = try? await listService.fetchLists()
            } catch {
                onUpdate(ListMemberOptimistic.applyingRemoval(originalList, memberId: placeholderId))
                errorMessage = error.localizedDescription
                isProcessing = false
                return
            }

            isProcessing = false
        }
    }

    private func changeRole(userId: String, currentRole: String, newRole: String) {
        // The picker used to sit on the old role until a fetchLists came back
        // (task 33fc21fc). Show the new one now; put it back if the server refuses.
        let originalList = list
        onUpdate(ListMemberOptimistic.applyingRoleChange(list, userId: userId, role: newRole))

        _Concurrency.Task {
            do {
                try await ListMembershipActions.changeRole(listId: list.id, userId: userId, to: newRole)

                // Refresh list data — parent chain propagates via onChange guard
                _ = try? await listService.fetchLists()
            } catch {
                onUpdate(originalList)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func removeMember(userId: String, email: String) {
        AppLog.debug("🗑️ [ListMembershipTab] Removing member: userId=\(userId), email=\(AppLog.redact(email: email))")
        // Track removal so UI stays correct even if stale data flows in.
        if !email.isEmpty {
            removedMemberEmails.insert(email)
        }

        // View-level optimistic update on the current list snapshot so the
        // row disappears immediately. The service also updates its caches
        // and queues the API call for offline resilience.
        onUpdate(ListMemberOptimistic.applyingRemoval(list, userId: userId))

        let originalList = list
        ListService.shared.removeMemberFromCachedList(listId: list.id, userId: userId)

        _Concurrency.Task {
            do {
                try await ListMembershipActions.removeMember(listId: list.id, userId: userId)
                AppLog.debug("✅ [ListMembershipTab] Removed member from list")
            } catch {
                // Revert on failure.
                if !email.isEmpty {
                    removedMemberEmails.remove(email)
                }
                onUpdate(list)
                ListService.shared.restoreCachedList(listId: list.id, from: originalList)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func removeInvitation(invitationId: String, email: String) {
        AppLog.debug("🗑️ [ListMembershipTab] Removing invitation: id=\(invitationId), email=\(AppLog.redact(email: email))")

        // Track removal so invitation doesn't reappear from stale data.
        removedMemberEmails.insert(email)

        // View-level optimistic update so the invitation row disappears
        // immediately; the service also touches the cached list + calls API.
        var updatedList = list
        updatedList.invitations?.removeAll { $0.id == invitationId }
        onUpdate(updatedList)

        _Concurrency.Task {
            do {
                try await ListMembershipActions.cancelInvitation(
                    listId: list.id,
                    invitationId: invitationId,
                    email: email
                )
            } catch {
                AppLog.debug("⚠️ [ListMembershipTab] Cancel invitation failed: \(error.localizedDescription)")
                // Service has already restored its cache; the view-level
                // optimistic removal stays (matches prior behavior — user
                // doesn't need to see the error).
            }
        }
    }

    // MARK: - AI Agents Functions

    /// The agent list itself — fetch, filter and the offline cache — is
    /// `ListMembershipActions.availableAgents()`, shared with the Mac. Only the GitHub status is
    /// iOS's own, because only iOS has somewhere to show it.
    private func loadAiProviders() async {
        loadingAiProviders = true
        defer { loadingAiProviders = false }

        availableAiAgents = ListMembershipActions.shared(await ListMembershipActions.availableAgents())
        isGitHubConnected = (try? await apiClient.getGitHubStatus())?.isGitHubConnected ?? false
    }

    /// The SHARED rule (AITD-399) — `removedMemberEmails` is why iOS passes `excluding:`: a row
    /// removed a moment ago must not come back looking like a member when stale list data lands.
    private func isAgentMember(agentEmail: String?) -> Bool {
        ListMembershipRoster.isMember(email: agentEmail, of: list, excluding: removedMemberEmails)
    }

    private func addCodingAgent(agent: User) {
        // Clear any stale removal tracking for this agent
        if let email = agent.email { removedMemberEmails.remove(email) }

        _Concurrency.Task {
            do {
                try await ListMembershipActions.addAgent(agent, toList: list.id)

                // Refresh list data — parent chain propagates via onChange guard
                _ = try? await listService.fetchLists()
            } catch {
                AppLog.debug("❌ [ListMembershipTab] Failed to add agent: \(error)")
                errorMessage = error.localizedDescription
            }
        }
    }

    /// The optimistic edit needs the agent's USER ID up front — it has to know which row to hide
    /// before the call goes out — so the email-to-id hop happens here, through the shared roster
    /// rule, rather than inside `ListMembershipActions.removeAgent`.
    private func removeCodingAgent(agent: User) {
        removingAgents.insert(agent.id)

        guard let email = agent.email,
              let userId = ListMembershipRoster.memberId(forEmail: email, in: list) else {
            AppLog.debug("⚠️ [ListMembershipTab] Agent not found in list members")
            removingAgents.remove(agent.id)
            return
        }

        // Track removal so UI stays correct even if stale data flows in
        removedMemberEmails.insert(email)

        // Optimistic update: remove agent from list immediately
        var updatedList = list
        // `listMembers` only — the legacy arrays are not a roster this screen reads (AITD-316).
        updatedList.listMembers?.removeAll { $0.userId == userId || $0.user?.id == userId }
        onUpdate(updatedList)

        // Also update cached list so change persists across view dismissals
        let originalList = list
        ListService.shared.removeMemberFromCachedList(listId: list.id, userId: userId)

        // Sync with server in background
        _Concurrency.Task {
            defer { removingAgents.remove(agent.id) }

            do {
                try await ListMembershipActions.removeMember(listId: list.id, userId: userId)
                AppLog.debug("✅ [ListMembershipTab] Removed \(AppLog.redact(email: email)) from list")
            } catch {
                // Revert on failure
                AppLog.debug("❌ [ListMembershipTab] Failed to remove agent: \(error)")
                removedMemberEmails.remove(email)
                onUpdate(list)
                ListService.shared.restoreCachedList(listId: list.id, from: originalList)
                errorMessage = error.localizedDescription
            }
        }
    }
}
