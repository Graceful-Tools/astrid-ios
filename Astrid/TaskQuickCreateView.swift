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

                // Priority section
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

                // Info section
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("share.default_list_note", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundColor(.secondary)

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

    private func saveTask() {
        guard let taskData = SharedTaskDraft.taskData(
            title: taskTitle, notes: taskDescription, priority: selectedPriority, file: fileData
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
