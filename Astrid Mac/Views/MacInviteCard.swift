//  MacInviteCard.swift
//  Astrid for Mac — inviting somebody by address, with the people you know as you type. A list's
//  Members tab and a project's (ADEV-1679) draw this one card.

#if os(macOS)
import SwiftUI

struct MacInviteCard<Scope: View>: View {
    static var roles: [String] { ["member", "admin"] }

    /// Leaves out of the suggestions whoever is on this list already.
    let excludeListId: String?
    /// Sends the invitation, then calls the last argument to empty the field. On a failure it stays.
    let invite: (_ email: String, _ role: String, _ clear: @escaping () -> Void) -> Void
    /// Where the person goes, or what that includes.
    @ViewBuilder let scope: () -> Scope

    @State private var email = ""
    @State private var role = "member"
    @State private var suggestions: [ContactSearchResult] = []

    var body: some View {
        MacSettingsCard(systemImage: "envelope", title: NSLocalizedString("mac.invite", comment: "")) {
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions) { c in
                        Button { email = c.email; suggestions = [] } label: {
                            Text(MacContactPick.display(name: c.name, email: c.email))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .background(Theme.bgSecondary).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                TextField(NSLocalizedString("members.invite_email", comment: ""), text: $email)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                    .onChange(of: email) { searchContacts() }
                Picker("", selection: $role) {
                    ForEach(Self.roles, id: \.self) {
                        Text(MacMemberRoleLabel.title(for: $0)).tag($0)
                    }
                }.labelsHidden().frame(width: 110)
                Button(NSLocalizedString("mac.invite", comment: ""), action: send)
                    .disabled(!canInvite)
            }
            scope()
        }
    }

    private var canInvite: Bool { EmailAddress.isPlausible(email) }

    private func send() {
        guard canInvite else { return }
        invite(EmailAddress.trimmed(email), role) { email = "" }
    }

    private func searchContacts() {
        let q = email.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, !q.contains("@") else { suggestions = []; return }
        _Concurrency.Task {
            let hits = (try? await ContactsService.shared.searchContacts(query: q, excludeListId: excludeListId)) ?? []
            suggestions = Array(hits.prefix(5))
        }
    }
}
#endif
