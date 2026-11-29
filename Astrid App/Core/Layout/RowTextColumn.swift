import CoreGraphics

/// Where text starts in a task row, and in the list header above the rows (ADEV-454, core DS39).
///
/// A row is `row-padding-x` | the leading control (`leading-control`, the checkbox or a face) |
/// `row-gap` | the title and its metadata. The header's title starts in that same column, and
/// its menu glyph sits centred in the leading control's column, so the hamburger lines up over
/// the checkboxes and "My Tasks" over the task titles. 16 + 34 + 12 = 62 comfortable, the same
/// 62 that DS11 gives the details panel's field content.
///
/// The header had its own numbers (22 before the glyph, 10 after), which put its title at 56,
/// six points left of every title under it.
enum RowTextColumn {
    static let paddingX: CGFloat = AstridTokens.Layout.Comfortable.rowPaddingX
    static let control: CGFloat = AstridTokens.Size.Comfortable.leadingControl
    static let gap: CGFloat = AstridTokens.Layout.Comfortable.rowGap

    /// The text column's distance from the card's leading edge.
    static var textInset: CGFloat { paddingX + control + gap }

    /// Padding either side of a glyph `width` wide that centres it in the leading control's
    /// column and starts what follows at `textInset`.
    static func centeringInLeadingColumn(width: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
        let slack = (control - width) / 2
        return (paddingX + slack, gap + slack)
    }
}
