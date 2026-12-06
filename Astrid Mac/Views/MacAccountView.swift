//  MacAccountView.swift
//  Astrid for Mac — profile + account management (B1 + B2).
//
//  Profile display/edit, sign-out, and delete-account. All via the shared services
//  (AccountService / AuthManager). Shown in the Settings scene's Account tab.

#if os(macOS)
import SwiftUI
import AppKit

struct MacAccountView: View {
    @StateObject private var auth = AuthManager.shared
    @State private var name = ""
    @State private var savedFlash = false
    @State private var showDelete = false
    @State private var isExporting = false
    @State private var profileTarget: MacProfileTarget?   // your photo/name → your profile (0994eabb)

    // The shared settings column and cards, like every other tab (ADEV-633). This was the last
    // grouped Form pinned at 460pt: a navy strip down the middle of the window, grey either side.
    var body: some View {
        MacSettingsColumn {
            MacSettingsCard(systemImage: "person.crop.circle", title: NSLocalizedString("profile.title", comment: "")) {
                HStack(spacing: Theme.spacing12) {
                    avatar
                    VStack(alignment: .leading, spacing: Theme.spacing2) {
                        Text(auth.currentUser?.displayName ?? "—").macFont(.headline).foregroundStyle(Theme.textPrimary)
                        Text(auth.currentUser?.email ?? "").macFont(.caption).foregroundStyle(Theme.textMuted)
                    }
                }
                .contentShape(Rectangle())
                .macOpensProfile(MacProfileLink.ownUserId(auth.currentUser), target: $profileTarget)
                MacSettingsField(label: NSLocalizedString("settings.account.name_placeholder", comment: "")) {
                    TextField(NSLocalizedString("settings.account.name_placeholder", comment: ""), text: $name)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .onSubmit(saveName)
                }
                if savedFlash { Text(NSLocalizedString("messages.saved", comment: "")).macFont(.caption).foregroundStyle(Theme.success) }
                Button(NSLocalizedString("sign_out", comment: "")) { _Concurrency.Task { try? await auth.signOut() } }
                    .accessibilityIdentifier("account.destructive.signOut")
            }

            MacSettingsCard(systemImage: "square.and.arrow.up", title: NSLocalizedString("settings.account.your_data", comment: "")) {
                HStack(spacing: Theme.spacing8) {
                    Menu {
                        Button(NSLocalizedString("mac.export_json", comment: "")) { export(format: "json") }
                        Button(NSLocalizedString("mac.export_csv", comment: "")) { export(format: "csv") }
                    } label: {
                        Text(NSLocalizedString("mac.export_data", comment: ""))
                    }
                    .fixedSize()
                    .disabled(isExporting)
                    if isExporting { ProgressView().controlSize(.small) }
                }
            }

            MacSettingsCard(systemImage: "exclamationmark.triangle",
                            title: NSLocalizedString("messages.danger_zone", comment: ""), tone: .danger) {
                Button(NSLocalizedString("settings.account.delete_account", comment: ""), role: .destructive) { showDelete = true }
                    .accessibilityIdentifier("account.destructive.deleteAccount")
            }
        }
        .onAppear { name = auth.currentUser?.name ?? "" }
        .sheet(isPresented: $showDelete) { MacDeleteAccountSheet() }
        .sheet(item: $profileTarget) { target in MacUserProfileView(userId: target.id) }
    }

    /// Fetch the account export from the shared service, then save it via an NSSavePanel.
    private func export(format: String) {
        isExporting = true
        AppActions.perform("Export data") {
            defer { isExporting = false }
            let data = try await AccountService.shared.exportAccountData(format: format)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = MacDataExport.fileName(format: format, date: Date())
            panel.allowedContentTypes = [MacDataExport.contentType(format: format)]
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url)
            }
        }
    }

    @ViewBuilder private var avatar: some View {
        if let s = auth.currentUser?.image, let url = URL(string: s) {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                .frame(width: 44, height: 44).clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill").resizable().frame(width: 44, height: 44)
                .foregroundStyle(Theme.accent)
        }
    }

    private func saveName() {
        guard let n = MacAccountRules.renamed(from: auth.currentUser?.name, to: name) else { return }
        AppActions.perform("Update name") {
            _ = try await AccountService.shared.updateAccount(name: n, email: nil, image: nil)
            savedFlash = true
        }
    }
}

/// Delete-account confirmation — requires typing DELETE, then wipes + signs out.
struct MacDeleteAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = ""
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(NSLocalizedString("settings.account.delete_account", comment: "")).macFont(.headline).foregroundStyle(Theme.errorInk)
            Text(NSLocalizedString("mac.delete_account_warning", comment: ""))
                .macFont(.callout).foregroundStyle(Theme.textSecondary)
            TextField(NSLocalizedString("mac.type_delete_confirm", comment: ""), text: $confirm).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(NSLocalizedString("actions.cancel", comment: "")) { dismiss() }.keyboardShortcut(.escape, modifiers: [])
                Button(NSLocalizedString("settings.account.delete_account", comment: ""), role: .destructive, action: delete)
                    .buttonStyle(.borderedProminent).tint(Theme.error)
                    .disabled(!MacAccountRules.mayDelete(confirmation: confirm, working: working))
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(Theme.bgPrimary)
    }

    private func delete() {
        working = true
        AppActions.perform("Delete account") {
            defer { working = false }
            try await AccountService.shared.deleteAccount()
            try? await AuthManager.shared.signOut()
            dismiss()
        }
    }
}
/// The account screen's two guards (AITD-540). Rename and delete both go through `AccountService`;
/// these decide whether either is sent at all.
enum MacAccountRules {
    /// The name to save, or nil when there is nothing to save — empty after trimming, or unchanged.
    static func renamed(from current: String?, to typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != current else { return nil }
        return name
    }

    /// Delete asks first: the button stays disabled until "DELETE" is typed exactly, and while a
    /// delete is already on its way.
    static func mayDelete(confirmation: String, working: Bool) -> Bool {
        confirmation == "DELETE" && !working
    }
}
#endif
