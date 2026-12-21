import SwiftUI

/// Layout metrics that keep `InlineTextAreaEditor`'s placeholder aligned with
/// the caret.
///
/// SwiftUI's `TextEditor` is backed by a `UITextView` whose text container
/// adds its own insets *inside* any SwiftUI `.padding(...)`: a default
/// `lineFragmentPadding` of 5pt horizontally and a `textContainerInset` of
/// 8pt vertically. Glyphs and the caret render at `containerPadding + inset`,
/// so a plain `Text` placeholder given the same `.padding(...)` lands at
/// `containerPadding` only — leaving the placeholder and caret out of sync.
/// The placeholder uses `placeholder*Padding` to sit on the real text origin.
enum InlineTextAreaMetrics {
    /// SwiftUI padding applied around the TextEditor and placeholder.
    static let containerPadding: CGFloat = 12

    /// `UITextView.textContainer.lineFragmentPadding` default.
    static let textViewHorizontalInset: CGFloat = 5
    /// `UITextView.textContainerInset` default top/bottom.
    static let textViewVerticalInset: CGFloat = 8

    /// Where the TextEditor renders glyphs and the caret, measured from the
    /// editor container's top-leading corner.
    static let textOriginLeading = containerPadding + textViewHorizontalInset
    static let textOriginTop = containerPadding + textViewVerticalInset

    /// Padding the placeholder must use so it lands exactly on the caret.
    static let placeholderLeadingPadding = textOriginLeading
    static let placeholderTopPadding = textOriginTop
}

/// Inline multiline text editor (for descriptions)
/// Supports markdown rendering when not editing, and @/#/! autocomplete while editing
struct InlineTextAreaEditor: View {
    @ThemedPalette private var palette
    let label: String
    @Binding var text: String
    var placeholder: String = ""
    var onSave: (() -> Void)?
    /// Stamped on the display text and on the editor that replaces it, and on nothing else —
    /// on the container it would land on the label too (AITD-528).
    var accessibilityIdentifier: String? = nil
    /// Shows the expand button that opens the text full screen (AITD-577) — the task
    /// description wants it; a list's one-line blurb does not.
    /// With it, tapping the text to write opens the full-screen reader already editing rather
    /// than the few-line box below (AITD-649).
    var offersFullScreen: Bool = false

    @State private var isEditing = false
    @State private var readerEntry: DescriptionReader.Entry?
    @FocusState private var isFocused: Bool

    private var defaultTextColor: Color {
        palette.textPrimary
    }
    private var mutedColor: Color {
        palette.textMuted
    }
    private var bgColor: Color {
        palette.bgSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(spacing: 0) {
                Text(label)
                    .font(Theme.Typography.caption1())
                    .foregroundColor(palette.textSecondary)
                Spacer(minLength: 0)
                if offersFullScreen {
                    DescriptionExpandButton(text: $text, onSave: onSave,
                                            onExpand: { readerEntry = .expand })
                }
            }

            if isEditing {
                // Standard TextEditor — no overlay, no cursor alignment issues
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        // Offset onto the TextEditor's real text origin so the
                        // placeholder and caret line up. A plain
                        // `.padding(containerPadding)` ignores the backing
                        // UITextView's internal insets — see InlineTextAreaMetrics.
                        Text(placeholder)
                            .font(Theme.Typography.body())
                            .foregroundColor(mutedColor)
                            .padding(.leading, InlineTextAreaMetrics.placeholderLeadingPadding)
                            .padding(.trailing, InlineTextAreaMetrics.placeholderLeadingPadding)
                            .padding(.top, InlineTextAreaMetrics.placeholderTopPadding)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $text)
                        .font(Theme.Typography.body())
                        .foregroundColor(defaultTextColor)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 100)
                        .padding(InlineTextAreaMetrics.containerPadding)
                        .focused($isFocused)
                        .accessibilityIdentifier(accessibilityIdentifier ?? "")
                        .onChange(of: isFocused) { _, focused in
                            if !focused && isEditing {
                                isEditing = false
                                onSave?()
                            }
                        }
                }
                .background(palette.bgTertiary)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button(NSLocalizedString("actions.done", comment: "Done")) {
                            isFocused = false
                        }
                    }
                }
            } else {
                // Display mode — drawn by the block renderer comments use, so a table, a list or
                // a traffic-light grid looks the same here as in a comment (AITD-659).
                Group {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(Theme.Typography.body())
                            .foregroundColor(mutedColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.spacing12)
                            .background(bgColor)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    } else {
                        MarkdownText(source: text, defaultColor: defaultTextColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.spacing12)
                            .background(bgColor)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    }
                }
                .accessibilityIdentifier(accessibilityIdentifier ?? "")
                .onTapGesture {
                    if offersFullScreen {
                        readerEntry = .write
                    } else {
                        isEditing = true
                        isFocused = true
                    }
                }
            }
        }
        .fullScreenCover(item: $readerEntry) { entry in
            DescriptionReaderView(text: $text, isReadOnly: false, onSave: onSave, entry: entry)
        }
    }
}
