import SwiftUI

/// List Settings' Project & Agents tab on iPhone and iPad (ADEV-529): which project the list is in, and
/// its board. The rest is `ProjectAgentsPage`, which the Mac and Project settings draw too (ADEV-1685).
struct ListProjectAgentsTab: View {
    @ThemedPalette private var palette

    let list: TaskList
    /// Core's tab, with its sections in order.
    let tab: ListSettingsLayout.Tab
    let onUpdate: (TaskList) -> Void
    /// The list as it is after a change that is already saved.
    let onSaved: (TaskList) -> Void

    // Project status board state
    @State private var showingDisableBoardConfirmation = false
    @State private var boardOperationInFlight = false
    @State private var boardError: String?

    var body: some View {
        ProjectAgentsPage(subject: .list(list), tab: tab, onSaved: onSaved) { projectSection }
        .alert("Disable board?", isPresented: $showingDisableBoardConfirmation) {
            Button(NSLocalizedString("actions.cancel", comment: ""), role: .cancel) { }
            Button("Disable", role: .destructive) {
                disableBoard()
            }
        } message: {
            Text(ProjectPeople.deletionDetail(
                "This removes the project and its status columns. The list keeps its tasks, but completed tasks stay completed and active tasks lose any status.",
                projectId: showingDisableBoardConfirmation ? list.projectId : nil))
        }
    }

    // MARK: - Sections

    /// Which project the list is in, and its board.
    private var projectSection: some View {
        Section {
            // Which project the list is in, and where it may move (AITD-682).
            ListProjectSettingsRow(list: list)
            if list.projectId != nil {
                Button(action: { ProjectPeople.askToDelete(projectId: list.projectId) { showingDisableBoardConfirmation = true } }) {
                    HStack {
                        Image(systemName: "rectangle.split.3x1")
                        Text("Disable Board")
                    }
                    .foregroundColor(palette.errorInk)
                }
                .disabled(boardOperationInFlight)
            } else {
                Button(action: createBoard) {
                    HStack {
                        Image(systemName: "rectangle.split.3x1")
                        Text(NSLocalizedString("list_settings.row.create_project", comment: ""))
                        if boardOperationInFlight {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(boardOperationInFlight)
            }
            if let boardError {
                Text(boardError)
                    .font(.footnote)
                    .foregroundStyle(palette.errorInk)
            }
        } header: {
            Text(NSLocalizedString("list_settings.section.project", comment: ""))
        } footer: {
            Text(list.projectId == nil
                 ? "Creates a project and seeds Ready / Doing / Waiting status columns. Inbox and Done are virtual."
                 : "Removes the project + its status columns. This list will detach but keep its tasks.")
                .font(.footnote)
        }
    }


    // MARK: - Project board

    private func createBoard() {
        boardOperationInFlight = true
        boardError = nil
        _Concurrency.Task {
            do {
                // Create the project AND attach this list to it as the
                // regular (domain) list. Without the second step the
                // board's Inbox column stays empty because
                // the core's board finds no list with the projectId.
                _ = try await ProjectService.shared.createBoardForList(list)
                await MainActor.run {
                    boardOperationInFlight = false
                    // createBoardForList set the list's projectId in
                    // ListService; push the fresh list up so this tab
                    // re-renders and the button flips to "Disable Board".
                    if let fresh = ListService.shared.lists.first(where: { $0.id == list.id }) {
                        onUpdate(fresh)
                    }
                }
            } catch {
                await MainActor.run {
                    boardOperationInFlight = false
                    boardError = "Couldn't create board: \(error.localizedDescription)"
                }
            }
        }
    }

    private func disableBoard() {
        guard let projectId = list.projectId else { return }
        boardOperationInFlight = true
        boardError = nil
        _Concurrency.Task {
            do {
                _ = try await ProjectService.shared.deleteProject(id: projectId)
                await MainActor.run {
                    boardOperationInFlight = false
                    // deleteProject detached the list in ListService;
                    // push the fresh (projectId-cleared) list up so the
                    // button flips back to "Create Board".
                    if let fresh = ListService.shared.lists.first(where: { $0.id == list.id }) {
                        onUpdate(fresh)
                    }
                }
            } catch {
                await MainActor.run {
                    boardOperationInFlight = false
                    boardError = "Couldn't disable board: \(error.localizedDescription)"
                }
            }
        }
    }
}
