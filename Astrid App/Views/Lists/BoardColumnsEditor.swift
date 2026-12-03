//  BoardColumnsEditor.swift
//  List Settings' board columns editor (ADEV-540; web `ManageStatusesPanel`), shared by iOS's
//  `ListProjectAgentsTab` and the Mac's `MacListProjectAgentsTab`. Each row offers what
//  `BoardColumnsEditing` says from core's `operations`; writes go through `ProjectService`, and
//  core's refusal (a built-in name, a duplicate) is shown under the rows as core words it.

import AstridCore
import SwiftUI

struct BoardColumnsEditor<Row: View>: View {
    let list: TaskList
    /// Core's `boardColumns` row operations; empty draws nothing.
    let operations: [String]
    /// Wraps the editor in the platform's own section or card.
    let row: (AnyView) -> Row

    @ObservedObject private var projectService = ProjectService.shared
    @ThemedPalette private var palette
    @State private var statuses: [BoardColumnStatus] = []
    @State private var newName = ""
    @State private var renaming: BoardColumnStatus?
    @State private var renameText = ""
    @State private var removing: BoardColumnStatus?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Group {
            if !operations.isEmpty {
                row(AnyView(content))
            }
        }
        .task(id: "\(list.id)|\(list.projectId ?? "")") { await load() }
        .onChange(of: projectService.projects) { _, _ in _Concurrency.Task { await load() } }
        .alert(NSLocalizedString("list_settings.board_columns.rename", comment: ""),
               isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(NSLocalizedString("list_settings.board_columns.new_placeholder", comment: ""), text: $renameText)
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { renaming = nil }
            Button(NSLocalizedString("actions.save", comment: "")) {
                guard let status = renaming, let name = BoardColumnsEditing.newName(renameText) else { return }
                write { try await projectService.renameBoardStatus(listId: list.id, role: status.id, name: name) }
            }
        }
        .confirmationDialog(removing.map { $0.name } ?? "",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(NSLocalizedString("actions.remove", comment: ""), role: .destructive) {
                guard let status = removing else { return }
                write { try await projectService.removeBoardStatus(listId: list.id, role: status.id) }
            }
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { removing = nil }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            ForEach(statuses) { status in
                statusRow(status, offer: BoardColumnsEditing.offer(for: status, in: statuses, operations: operations))
            }
            if BoardColumnsEditing.offersAdd(operations: operations) {
                HStack(spacing: Theme.spacing8) {
                    TextField(NSLocalizedString("list_settings.board_columns.new_placeholder", comment: ""), text: $newName)
                        .onSubmit(add)
                        .accessibilityIdentifier("listSettings.boardColumns.newName")
                    Button(NSLocalizedString("actions.add", comment: ""), action: add)
                        .disabled(busy || BoardColumnsEditing.newName(newName) == nil)
                }
            }
            if let error {
                Text(error)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.errorInk)
            }
            Text(NSLocalizedString("list_settings.board_columns.footer", comment: ""))
                .font(Theme.Typography.caption1())
                .foregroundColor(palette.textMuted)
        }
        .accessibilityIdentifier("listSettings.boardColumns")
    }

    private func statusRow(_ status: BoardColumnStatus, offer: BoardColumnsEditing.Offer) -> some View {
        HStack(spacing: Theme.spacing8) {
            Text(status.name)
                .foregroundColor(palette.textPrimary)
            Spacer()
            if offer.moveUp {
                Button { write { try await projectService.moveBoardStatus(listId: list.id, role: status.id, up: true) } } label: {
                    Image(systemName: "chevron.up")
                }
                .accessibilityLabel(NSLocalizedString("list_settings.board_columns.move_up", comment: ""))
            }
            if offer.moveDown {
                Button { write { try await projectService.moveBoardStatus(listId: list.id, role: status.id, up: false) } } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel(NSLocalizedString("list_settings.board_columns.move_down", comment: ""))
            }
            if offer.rename {
                Button {
                    renameText = status.name
                    renaming = status
                } label: {
                    Image(systemName: "pencil")
                }
                .accessibilityLabel(NSLocalizedString("list_settings.board_columns.rename", comment: ""))
            }
            if offer.remove {
                Button { removing = status } label: {
                    Image(systemName: "trash")
                        .foregroundColor(palette.errorInk)
                }
                .accessibilityLabel(NSLocalizedString("actions.remove", comment: ""))
            }
        }
        .buttonStyle(.borderless)
        .disabled(busy)
        .accessibilityIdentifier("listSettings.boardColumns.\(status.id)")
    }

    private func add() {
        guard let name = BoardColumnsEditing.newName(newName) else { return }
        write {
            try await projectService.addBoardStatus(listId: list.id, name: name)
            newName = ""
        }
    }

    private func load() async {
        guard let loaded = try? await projectService.boardStatuses(listId: list.id) else { return }
        statuses = loaded
    }

    private func write(_ action: @escaping () async throws -> Void) {
        busy = true
        error = nil
        _Concurrency.Task {
            do {
                try await action()
            } catch {
                // Core's refusal is already the web's sentence ("Ready" is a built-in status).
                self.error = (error as? CoreFailure)?.message ?? error.localizedDescription
            }
            await load()
            busy = false
        }
    }
}
