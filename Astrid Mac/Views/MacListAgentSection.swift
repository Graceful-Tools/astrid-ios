//  MacListAgentSection.swift
//  Astrid for Mac — the AI agent rows in the list's own edit sheet (AITD-380), which opens from the
//  sidebar's right-click and the board's strip. The rows are `AgentSettingsRows`, the ones List Settings
//  and Project settings draw on every platform (ADEV-1685); this adds the sheet's divider and heading.

#if os(macOS)
import SwiftUI

struct MacListAgentSection: View {
    let list: TaskList
    var showsHeading = true

    var body: some View {
        // The SHARED rule, asked and never restated (ASTRID.md §0 rule 8).
        if ListPermissions.canEditSettings(list, userId: AuthManager.shared.userId) {
            if showsHeading { Divider() }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                if showsHeading {
                    Text(NSLocalizedString("lists.ai_agent.section", comment: ""))
                        .macFont(.caption).foregroundStyle(Theme.textSecondary)
                }
                AgentSettingsRows(subject: .list(list))
            }
        }
    }
}
#endif
