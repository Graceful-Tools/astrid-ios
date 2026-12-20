import SwiftUI

/// Quick task creation UI for Share Extension
/// Minimal interface focused on speed - full editing available in main app
struct TaskQuickCreateView: View {
    let draft: SharedTaskDraft?
    private var fileData: SharedFileData? { draft?.file }
    let onSave: (SharedTaskData) -> Void
    let onCancel: () -> Void

    @State private var taskTitle: String = ""
    @State private var taskDescription: String = ""
    @State private var selectedPriority: Int = 0
    @FocusState private var isTitleFocused: Bool

    /// Core's share composer as the app left it (ADEV-962); nil until the app has run once, and
    /// then the sheet files into the default list with no Due row, as it always did.
    private let composer: SharedComposer? = ShareDataManager.shared.loadComposer()
    /// The List row's pick; nil is the app's default list.
    @State private var selectedListId: String?
    @State private var didPickList = false
    @State private var hasDueDate = false
    @State private var dueDate = Date()

    // The extension's own Astrid/<lang>.lproj/Localizable.strings (ADEV-956): it is its own
    // bundle and cannot read the app's catalogue.
    private let priorities: [(value: Int, name: LocalizedStringKey, icon: String)] = [
        (value: 0, name: "share.priority_none", icon: "circle"),
        (value: 1, name: "share.priority_low", icon: "flag.fill"),
        (value: 2, name: "share.priority_medium", icon: "flag.fill"),
        (value: 3, name: "share.priority_high", icon: "flag.fill")
    ]

    var body: some View {
        NavigationView {
            Form {
                // File preview section
                if let fileData = fileData {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: fileData.iconName)
                                .font(.system(size: 32))
                                .foregroundStyle(.tint)   // the extension's accent, never a hardcoded blue (ADEV-108)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(fileData.fileName)
                                    .font(.subheadline)
                                    .lineLimit(2)

                                Text(fileData.formattedSize)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Spacer()
                        }
                        .padding(.vertical, 8)
                    } header: {
                        Text("share.attachment")
                    }
                }

                // Task details section
                Section {
                    TextField("share.task_title", text: $taskTitle)
                        .focused($isTitleFocused)
                        .font(.body)

                    TextField("share.description_optional", text: $taskDescription, axis: .vertical)
                        .lineLimit(3...5)
                        .font(.body)
                } header: {
                    Text("share.task_details")
                }

                // The List row, when core's share composer offers one (ADEV-962)
                if let composer, composer.offersListPick {
                    Section {
                        Picker("share.list", selection: listSelection) {
                            if composer.defaultListId == nil {
                                Text("share.list_default").tag(String?.none)
                            }
                            ForEach(composer.lists) { list in
                                Text(list.name).tag(String?.some(list.id))
                            }
                        }
                    }
                }

                // Priority section (the composer offers it on every share; drawn without one too)
                if composer?.offers("priority") ?? true {
                    Section {
                        Picker("share.priority", selection: $selectedPriority) {
                            ForEach(priorities, id: \.value) { priority in
                                Label(priority.name, systemImage: priority.icon)
                                    .tag(priority.value)
                            }
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("share.priority")
                    }
                }

                // The Due row, when the composer offers it: a day, all-day (ADEV-962)
                if composer?.offers("due") == true {
                    Section {
                        Toggle("share.due", isOn: $hasDueDate)
                        if hasDueDate {
                            DatePicker("share.due", selection: $dueDate, displayedComponents: .date)
                                .labelsHidden()
                        }
                    }
                }

                // Info section
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        if !(composer?.offersListPick ?? false) {
                            Label("share.default_list_note", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        if fileData != nil {
                            Label("share.upload_note", systemImage: "arrow.up.circle")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("share.create_task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("share.cancel") {
                        onCancel()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("share.save") {
                        saveTask()
                    }
                    .disabled(taskTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                // Auto-focus title field
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    isTitleFocused = true
                }

                // Pre-fill from what was shared (Shared/SharedContentLoader.swift)
                if let draft, taskTitle.isEmpty {
                    taskTitle = draft.title
                    taskDescription = draft.notes
                }
            }
        }
    }

    // MARK: - Actions

    /// The List row's selection: the composer's default until the person picks.
    private var listSelection: Binding<String?> {
        Binding(get: { didPickList ? selectedListId : composer?.defaultListId },
                set: { selectedListId = $0; didPickList = true })
    }

    private func saveTask() {
        let listId = (composer?.offersListPick ?? false) ? listSelection.wrappedValue : nil
        guard let taskData = SharedTaskDraft.taskData(
            title: taskTitle, notes: taskDescription, priority: selectedPriority, file: fileData,
            listId: listId, dueDate: hasDueDate ? dueDate : nil
        ) else { return }
        AppLog.debug("✅ [TaskQuickCreateView] Task created: \(taskData.title)")
        onSave(taskData)
    }
}

// MARK: - Preview

#Preview("With Image") {
    TaskQuickCreateView(
        draft: .file(SharedFileData(
            fileURL: URL(fileURLWithPath: "/tmp/test.jpg"),
            fileName: "vacation_photo.jpg",
            mimeType: "image/jpeg",
            fileSize: 2_500_000
        )),
        onSave: { _ in },
        onCancel: { }
    )
}

#Preview("Without File") {
    TaskQuickCreateView(
        draft: nil,
        onSave: { _ in },
        onCancel: { }
    )
}
