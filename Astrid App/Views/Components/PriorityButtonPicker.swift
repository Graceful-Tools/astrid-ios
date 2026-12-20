import SwiftUI

/// The task details' priority control on iOS: the shared `PriorityEditor` (ADEV-959) with an
/// optimistic save. Displays: ○ (none), ! (low), !! (medium), !!! (high)
struct PriorityButtonPicker: View {
    @Binding var priority: Task.Priority
    let onSave: ((Task.Priority) async throws -> Void)?
    /// Shows ONLY the selected priority; tap to change (Task 42013da7). Four 40pt buttons ate a
    /// whole row to display three options the task is not set to.
    var compact: Bool = false

    @State private var showingPicker = false

    var body: some View {
        if compact {
            // A POPOVER of the real buttons, not a Menu. A menu renders its rows in the system's
            // own style — it will not draw the priority colours, which are the whole point of
            // this control (42013da7). The popover shows the same four coloured buttons the
            // full-width picker has always used.
            Button { showingPicker = true } label: {
                PriorityFace.current(priority, layout: .detailCompact)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(Text(priority.pickerTitle))
            .popover(isPresented: $showingPicker) {
                PriorityEditor(selection: priority, layout: .detail) { tapped in
                    _Concurrency.Task {
                        await handlePriorityChange(tapped)
                        showingPicker = false
                    }
                }
                .padding(Theme.spacing16)
                // Without this a popover becomes a full sheet on iPhone, which is far too much
                // chrome for four buttons.
                .presentationCompactAdaptation(.popover)
            }
        } else {
            PriorityEditor(selection: priority, layout: .detail) { tapped in
                _Concurrency.Task { await handlePriorityChange(tapped) }
            }
        }
    }

    private func handlePriorityChange(_ newPriority: Task.Priority) async {
        guard priority != newPriority else { return }

        // Optimistic update: Update UI immediately - no blocking "smooth as butter"
        let oldPriority = priority
        priority = newPriority

        // Haptic feedback for immediate response
        let impact = UIImpactFeedbackGenerator(style: .light)
        impact.impactOccurred()

        // Capture onSave before entering detached task (Swift 6 concurrency fix)
        let saveAction = onSave

        // Fire-and-forget save in background - no isSaving state
        _Concurrency.Task.detached {
            do {
                if let saveAction = saveAction {
                    try await saveAction(newPriority)
                }
                // Success - priority already updated optimistically
            } catch {
                // Revert on failure
                await MainActor.run {
                    priority = oldPriority
                }
                AppLog.debug("❌ Failed to update priority: \(error)")
            }
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 24) {
        VStack(alignment: .leading, spacing: 8) {
            Text("Priority")
                .font(Theme.Typography.caption1())
                .foregroundColor(Theme.textSecondary)

            PriorityButtonPicker(priority: .constant(.high), onSave: nil)
        }
        .padding()

        VStack(alignment: .leading, spacing: 8) {
            Text("All States")
                .font(Theme.Typography.caption1())
                .foregroundColor(Theme.textSecondary)

            VStack(spacing: 12) {
                PriorityButtonPicker(priority: .constant(.none), onSave: nil)
                PriorityButtonPicker(priority: .constant(.low), onSave: nil)
                PriorityButtonPicker(priority: .constant(.medium), onSave: nil)
                PriorityButtonPicker(priority: .constant(.high), onSave: nil)
            }
        }
        .padding()
    }
    .background(Theme.bgPrimary)
}
