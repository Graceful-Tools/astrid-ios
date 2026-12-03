import SwiftUI

/// List Settings Modal with 3 tabs (matching mobile web app)
struct ListSettingsModal: View {
    @ThemedPalette private var palette
    @Environment(\.dismiss) var dismiss

    let list: TaskList
    let onUpdate: (TaskList) -> Void
    let onDelete: () -> Void
    var onLeave: (() -> Void)?

    // Mutable local copy — lives at the sheet root so @State is stable
    // (page-style TabView can destroy/recreate child views, wiping their @State)
    @State private var currentList: TaskList
    @State private var selectedTab = ListSettingsLayout.TabId.filters
    // Track removed member emails so we can re-apply removals if parent sends stale data
    @State private var removedMemberEmails = Set<String>()
    @State private var showingLeaveConfirmation = false
    @State private var isLeaving = false

    init(list: TaskList, onUpdate: @escaping (TaskList) -> Void, onDelete: @escaping () -> Void, onLeave: (() -> Void)? = nil) {
        self.list = list
        self.onUpdate = onUpdate
        self.onDelete = onDelete
        self.onLeave = onLeave
        self._currentList = State(initialValue: list)
    }

    /// Check if current user can edit settings (is owner or admin).
    /// Mirrors web's `canUserManageList` — only consults `listMembers`.
    /// The SHARED rule (task da56d096) — this was one of three hand-rolled copies, and
    /// the Mac one disagreed with it.
    private var canEditSettings: Bool {
        ListPermissions.canEditSettings(currentList, userId: AuthManager.shared.userId)
    }

    /// Core's tabs for this list (ADEV-529). Insights on every list but a saved filter (AITD-545)
    /// and the editor-only tabs are core's gates now.
    private var tabs: [ListSettingsLayout.Tab] {
        ListSettingsLayout.tabs(for: currentList, canEditSettings: canEditSettings)
    }

    private static func icon(for tabId: String) -> String {
        switch tabId {
        case ListSettingsLayout.TabId.filters: return "line.3.horizontal.decrease.circle"
        case ListSettingsLayout.TabId.membership: return "person.2"
        case ListSettingsLayout.TabId.insights: return "chart.xyaxis.line"
        case ListSettingsLayout.TabId.admin: return "gearshape"
        case ListSettingsLayout.TabId.projectAgents: return "cpu"
        default: return "square"
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: ListSettingsLayout.Tab) -> some View {
        switch tab.id {
        case ListSettingsLayout.TabId.filters:
            ListSortFiltersTab(list: currentList, onUpdate: handleUpdate)
        case ListSettingsLayout.TabId.membership:
            // `onLeave` is no longer gated on `!isOwner`: the tab asks
            // `ListMembershipRoster` which control to show, and for an owner that is
            // Transfer Ownership rather than nothing at all (AITD-392).
            ListMembershipTab(list: currentList,
                              onUpdate: handleLocalUpdate,
                              removedMemberEmails: $removedMemberEmails,
                              onLeave: { showingLeaveConfirmation = true },
                              onListRelinquished: { onLeave?() })
        case ListSettingsLayout.TabId.insights:
            ListInsightsView(listId: currentList.id)
        case ListSettingsLayout.TabId.admin:
            ListAdminTab(list: currentList, onUpdate: handleUpdate, onDelete: onDelete)
        case ListSettingsLayout.TabId.projectAgents:
            ListProjectAgentsTab(list: currentList, sections: tab.sectionIds, onUpdate: handleUpdate)
        default:
            EmptyView()
        }
    }

    /// Check if current user is the list owner.
    /// Through `TaskList.role(for:)` rather than comparing ids inline, so this cannot drift from
    /// web's `getUserRoleInList` (ASTRID.md §8 row 3, AITD-316).
    private var isOwner: Bool {
        guard let currentUserId = AuthManager.shared.userId else { return false }
        return currentList.role(for: currentUserId) == .owner
    }

    /// Update local state AND forward to parent (for sort/filter/admin changes)
    private func handleUpdate(_ updatedList: TaskList) {
        currentList = updatedList
        onUpdate(updatedList)
    }

    /// Update local state only — no parent notification (for membership changes
    /// that make their own API calls and don't need the parent to re-render)
    private func handleLocalUpdate(_ updatedList: TaskList) {
        currentList = updatedList
    }

    /// Leave the current list
    private func leaveList() {
        isLeaving = true
        _Concurrency.Task {
            do {
                try await ListService.shared.leaveList(listId: currentList.id)
                onLeave?()
            } catch {
                isLeaving = false
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // The tabs and their order are astrid-core's `listSettings` answer (ADEV-529):
                // Filters · Members · Insights (not on a saved filter) · Admin · Project & Agents,
                // the last two for editors only.
                Picker("", selection: $selectedTab) {
                    ForEach(tabs) { tab in
                        Label(NSLocalizedString(tab.titleKey ?? "", comment: ""), systemImage: Self.icon(for: tab.id))
                            .tag(tab.id)
                    }
                }
                .pickerStyle(.segmented)
                .padding(Theme.spacing16)

                Divider()

                TabView(selection: $selectedTab) {
                    ForEach(tabs) { tab in
                        tabContent(tab)
                            .tag(tab.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // The tabs are pages of one TabView, so a field focused on Admin stays first
                // responder after the user moves away: the keyboard sat over Filters with nothing
                // to type into, and opening the Who menu over it stalled the app (AITD-524).
                .onChange(of: selectedTab) {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
            .background(palette.bgPrimary)
            .navigationTitle(NSLocalizedString("lists.list_settings", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("actions.done", comment: "")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("listSettings.done")
                }
            }
            .alert(NSLocalizedString("lists.leave_list", comment: ""), isPresented: $showingLeaveConfirmation) {
                Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) {}
                Button(NSLocalizedString("lists.leave_list", comment: ""), role: .destructive) {
                    leaveList()
                }
            } message: {
                Text(NSLocalizedString("lists.leave_confirm", comment: "Are you sure you want to leave this list?"))
            }
            .onChange(of: list) {
                // Sync external updates into local state, but re-apply any
                // pending member removals so stale parent data can't revert them
                var incoming = list
                if !removedMemberEmails.isEmpty {
                    // `listMembers` only (AITD-316) — re-applying to the legacy arrays as well
                    // just kept two rosters alive that must never be branched on.
                    incoming.listMembers?.removeAll { removedMemberEmails.contains($0.user?.email ?? "") }
                }
                currentList = incoming
            }
        }
    }
}
