//  BoardRowsEditor.swift
//  List Settings' board rows editor (ADEV-541), shared by iOS's `ListProjectAgentsTab` and the
//  Mac's `MacListProjectAgentsTab`: which lists the project's board shows as rows, in what order.
//  Each row offers what `BoardRowsEditing` says from core's `operations`; reading and saving go
//  through `ProjectBoardRowsService` (core's `projectBoardRows` / `saveProjectBoardRows`), the
//  same rows the Mac's project board draws.

import SwiftUI

struct BoardRowsEditor<Row: View>: View {
    let list: TaskList
    /// Core's `boardRows` row operations; empty draws nothing.
    let operations: [String]
    /// Wraps the editor in the platform's own section or card.
    let row: (AnyView) -> Row

    @ObservedObject private var rows = ProjectBoardRowsService.shared
    @ObservedObject private var listService = ListService.shared
    @ThemedPalette private var palette

    private var projectId: String? { list.projectId }

    private var listsById: [String: TaskList] {
        Dictionary(listService.lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        Group {
            if !operations.isEmpty, let projectId {
                row(AnyView(content(projectId: projectId)))
            }
        }
        .task(id: projectId) {
            guard let projectId else { return }
            await rows.load(projectId: projectId)
        }
    }

    private func content(projectId: String) -> some View {
        let byId = listsById
        let rowIds = rows.rowIds(projectId: projectId)
        return VStack(alignment: .leading, spacing: Theme.spacing8) {
            ForEach(rowIds.compactMap { byId[$0] }) { rowList in
                listRow(rowList, projectId: projectId,
                        offer: BoardRowsEditing.offer(for: rowList.id, in: rowIds, operations: operations))
            }
            if BoardRowsEditing.offersAdd(operations: operations) {
                addMenu(projectId: projectId, byId: byId)
            }
            if rows.saveFailed == projectId {
                Text(NSLocalizedString("project_mode.board_save_failed", comment: ""))
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.errorInk)
            }
            Text(NSLocalizedString("list_settings.board_rows.footer", comment: ""))
                .font(Theme.Typography.caption1())
                .foregroundColor(palette.textMuted)
        }
        .accessibilityIdentifier("listSettings.boardRows")
    }

    private func listRow(_ rowList: TaskList, projectId: String, offer: BoardRowsEditing.Offer) -> some View {
        HStack(spacing: Theme.spacing8) {
            Text(rowList.name)
                .foregroundColor(palette.textPrimary)
            Spacer()
            if offer.moveUp {
                Button { move(rowList, projectId: projectId, up: true) } label: {
                    Image(systemName: "chevron.up")
                }
                .accessibilityLabel(NSLocalizedString("list_settings.board_columns.move_up", comment: ""))
            }
            if offer.moveDown {
                Button { move(rowList, projectId: projectId, up: false) } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel(NSLocalizedString("list_settings.board_columns.move_down", comment: ""))
            }
            if offer.remove {
                Button {
                    _Concurrency.Task { await rows.removeRow(projectId: projectId, listId: rowList.id) }
                } label: {
                    Image(systemName: "trash")
                        .foregroundColor(palette.errorInk)
                }
                .accessibilityLabel(String(format: NSLocalizedString("project_mode.board_remove_row", comment: ""),
                                           rowList.name))
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("listSettings.boardRows.\(rowList.id)")
    }

    private func addMenu(projectId: String, byId: [String: TaskList]) -> some View {
        let candidates = rows.candidateIds(projectId: projectId).compactMap { byId[$0] }
        return Menu {
            if candidates.isEmpty {
                Text(NSLocalizedString("project_mode.board_no_candidates", comment: ""))
            }
            ForEach(candidates) { candidate in
                Button(candidate.name) {
                    _Concurrency.Task { await rows.addRow(projectId: projectId, listId: candidate.id) }
                }
            }
        } label: {
            Label(NSLocalizedString("project_mode.board_add_list", comment: ""), systemImage: "plus")
        }
        .disabled(!rows.canAddRow(projectId: projectId))
        .accessibilityIdentifier("listSettings.boardRows.add")
    }

    private func move(_ rowList: TaskList, projectId: String, up: Bool) {
        _Concurrency.Task { await rows.moveRow(projectId: projectId, listId: rowList.id, up: up) }
    }
}
