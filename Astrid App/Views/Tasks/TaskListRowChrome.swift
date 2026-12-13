import SwiftUI

/// How a task row sits in a list view: the card's insets (the first row gets twice the top
/// margin), the screen's background behind it, and no separator, since the row is a card. A
/// list's list view and a project's list view both use it, so the two look the same (ADEV-900:
/// the project drew its rows with List's default insets and its own background).
private struct TaskListRowChrome: ViewModifier {
    let isFirst: Bool
    let background: Color

    func body(content: Content) -> some View {
        content
            .listRowBackground(background)
            .listRowSeparator(.hidden)  // The row is a card
            .listRowInsets(EdgeInsets(top: isFirst ? Theme.spacing8 : Theme.spacing4,
                                      leading: Theme.spacing8,
                                      bottom: Theme.spacing4,
                                      trailing: Theme.spacing8))
    }
}

extension View {
    /// A list view's task row chrome (ADEV-900).
    func taskListRowChrome(isFirst: Bool, background: Color) -> some View {
        modifier(TaskListRowChrome(isFirst: isFirst, background: background))
    }
}
