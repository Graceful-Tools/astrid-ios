import SwiftUI

/// The iOS task list's side of selecting several tasks by touch (ADEV-750): a task that leaves the
/// list leaves the selection, and a bulk Delete asks once, with the count (the ADEV-706 copy).
struct TouchSelectionDeleteAlert: ViewModifier {
    @Binding var selection: TouchSelection
    let displayed: [String]

    func body(content: Content) -> some View {
        content
            .onChange(of: displayed) { _, ids in selection.prune(displayed: ids) }
            .alert(BulkSelection.deleteConfirmation(count: selection.pendingDelete.count)?.title ?? "",
                   isPresented: Binding(get: { !selection.pendingDelete.isEmpty },
                                        set: { if !$0 { selection.pendingDelete = [] } })) {
                Button(NSLocalizedString("selection.delete.confirm", comment: ""), role: .destructive) {
                    selection.confirmDelete()
                }
                Button(CompletionConfirmation.cancelLabel, role: .cancel) { selection.pendingDelete = [] }
            } message: {
                Text(NSLocalizedString("selection.delete.message", comment: ""))
            }
    }
}
