import SwiftUI

/// Inline multi-list picker with search (matching mobile web)
struct InlineListsPicker: View {
    @ThemedPalette private var palette

    let label: String
    @Binding var selectedListIds: [String]
    let availableLists: [TaskList]
    let onSave: (() async -> Void)?
    var showLabel: Bool = true

    /// Not private, so a test can draw the row with its editor open (ADEV-1149).
    @State var isEditing = false
    @State private var tempSelection: Set<String> = []
    @State private var searchText = ""
    @State private var isSaving = false
    @State private var wasCancelled = false
    /// The last rows the core gave, drawn while a new search is out — never an empty flash.
    @State private var lastFiltered: [TaskList] = []
    @ObservedObject private var picks = ListPicks.shared

    /// Every list a task can be filed in that matches the search, in the sidebar's order — the
    /// core's answer (`listPicks`, CONTRACTS D28/D50), shared with the Mac's picker.
    var filteredLists: [TaskList] {
        ListPicks.lists(searchText, in: availableLists) ?? lastFiltered
    }

    var selectedLists: [TaskList] {
        ListsEditor.chosen(selectedListIds, in: availableLists)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            if showLabel {
                Text(label)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textSecondary)
            }

            if isEditing {
                VStack(spacing: Theme.spacing12) {
                    // Search
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(palette.textMuted)
                        TextField("Search lists...", text: $searchText)
                            .textFieldStyle(.plain)
                    }
                    .padding(Theme.spacing8)
                    .background(palette.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radiusSmall)
                            .stroke(palette.inputBorder, lineWidth: 1)
                    )
                    // The row's icon stays beside the search field (ADEV-1149).
                    .alignmentGuide(.rowMark) { $0[VerticalAlignment.center] }

                    // List selection — the shared editor (ADEV-959), the Mac popover's rows too.
                    ListsEditor(lists: filteredLists, selectedIds: tempSelection, layout: .detail) { id in
                        tempSelection = ListsEditor.toggled(tempSelection, id)
                    }

                    // Selected count
                    if !tempSelection.isEmpty {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Theme.success)
                            Text("\(tempSelection.count) list\(tempSelection.count == 1 ? "" : "s") selected")
                                .font(Theme.Typography.caption1())
                                .foregroundColor(palette.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, Theme.spacing8)
                    }

                    // Actions
                    HStack(spacing: Theme.spacing12) {
                        Button(NSLocalizedString("actions.cancel", comment: "")) {
                            wasCancelled = true
                            isEditing = false
                        }
                        .foregroundColor(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.spacing8)
                        .background(palette.bgSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))

                        Button("Close") {
                            saveLists()
                        }
                        .foregroundColor(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.spacing8)
                        .background(palette.bgSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                        .disabled(isSaving)
                        .opacity(isSaving ? 0.6 : 1.0)
                    }
                }
                .padding(Theme.spacing12)
                .background(palette.bgTertiary)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
            } else {
                Button {
                    tempSelection = Set(selectedListIds)
                    isEditing = true
                } label: {
                    VStack(alignment: .leading, spacing: Theme.spacing8) {
                        if selectedLists.isEmpty {
                            HStack {
                                Text(NSLocalizedString("picker.add_to_lists", comment: "Add to lists"))
                                    .font(Theme.Typography.body())
                                    .foregroundColor(palette.textMuted)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14))
                                    .foregroundColor(palette.textMuted)
                            }
                        } else {
                            // Show selected lists as badges
                            FlowLayout(spacing: Theme.spacing8) {
                                ForEach(selectedLists) { list in
                                    ListBadge(list: list)
                                }
                            }
                        }
                    }
                    .padding(Theme.spacing12)
                    .background(palette.bgSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                }
                .buttonStyle(.plain)
            }
        }
        .onChange(of: isEditing) { wasEditing, nowEditing in
            // Auto-save when picker closes (unless cancelled)
            if wasEditing && !nowEditing && !wasCancelled && !isSaving {
                // Check if selection changed
                if Set(selectedListIds) != tempSelection {
                    saveLists()
                }
            }
            // Reset cancelled flag when opening
            if nowEditing {
                wasCancelled = false
            }
        }
        .onDisappear {
            // Auto-save if view disappears while still editing (e.g., parent dismissed)
            if isEditing && !wasCancelled && !isSaving {
                if Set(selectedListIds) != tempSelection {
                    saveLists()
                }
            }
        }
        // Asked before anyone opens the picker, so the rows are there the moment it does.
        .task(id: searchText) {
            await ListPicks.ask(searchText)
            if let found = ListPicks.lists(searchText, in: availableLists) { lastFiltered = found }
        }
    }

    private func saveLists() {
        isSaving = true
        _Concurrency.Task {
            selectedListIds = Array(tempSelection)
            if let onSave = onSave {
                await onSave()
            }
            isSaving = false
            isEditing = false
        }
    }
}

// MARK: - List Badge

struct ListBadge: View {
    let list: TaskList
    @ThemedPalette private var palette

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            ListImageView(list: list, size: 8)
            Text(list.name)
                .font(Theme.Typography.caption1())
                .foregroundColor(palette.textPrimary)
        }
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing4)
        .background(palette.bgTertiary)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
    }
}

#Preview {
    let sampleLists = [
        TaskList(
            id: "1",
            name: "Personal",
            color: "#3b82f6",
            privacy: .PRIVATE,
            isVirtual: false
        ),
        TaskList(
            id: "2",
            name: "Work",
            color: "#ef4444",
            privacy: .PRIVATE,
            isVirtual: false
        ),
        TaskList(
            id: "3",
            name: "Shopping",
            color: "#10b981",
            privacy: .PRIVATE,
            isVirtual: false
        )
    ]

    VStack(spacing: 24) {
        InlineListsPicker(
            label: "Lists",
            selectedListIds: .constant([]),
            availableLists: sampleLists,
            onSave: nil
        )
        .padding()

        InlineListsPicker(
            label: "Lists",
            selectedListIds: .constant(["1", "2"]),
            availableLists: sampleLists,
            onSave: nil
        )
        .padding()
    }
    .background(Theme.bgPrimary)
}
