//  FilteredLineBar.swift
//  The thin line under a header that says which filters are on, and takes them or itself away:
//
//      Filtered: High priority, Assigned to me             Hide  Clear
//
//  One view for lists, projects and My Tasks, in list and board view, on iPhone, iPad and Mac. What
//  it says and what Clear does is `FilteredLineRule` (ADEV-1708); whether it is hidden,
//  `FilteredLineVisibility` (ADEV-1740). Long words truncate; Hide and Clear never do.

import AstridCore
import SwiftUI

struct FilteredLineBar: View {
    let line: FilteredLine
    /// Opens Sort & Filters.
    let onOpen: () -> Void
    let onHide: () -> Void
    let onClear: () -> Void

    @ThemedPalette private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: .zero) {
            Button(action: onOpen) {
                HStack(spacing: Theme.spacing4) {
                    Text(verbatim: line.label).fontWeight(.bold)
                    Text(verbatim: line.words)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Theme.spacing12)
                .filteredLineTarget()
            }
            .accessibilityLabel(Text(verbatim: line.sentence))
            .accessibilityHint(NSLocalizedString("lists.sort_and_filters", comment: ""))
            .accessibilityIdentifier("filteredLine")

            Button(action: onHide) {
                hideLabel
                    .foregroundStyle(palette.textSecondary)
                    .padding(.leading, Theme.spacing12)
                    .padding(.trailing, line.clear == nil ? Theme.spacing12 : .zero)
                    .filteredLineTarget()
            }
            .layoutPriority(1)
            .accessibilityLabel(NSLocalizedString("filtered.hide_sentence", comment: ""))
            .accessibilityIdentifier("filteredLine.hide")

            if let clear = line.clear {
                Button(action: onClear) {
                    Text(verbatim: clear.title)
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accentInk)
                        .fixedSize()
                        .padding(.horizontal, Theme.spacing12)
                        .filteredLineTarget()
                }
                .layoutPriority(1)
                .accessibilityLabel(Text(verbatim: clear.sentence))
                .accessibilityIdentifier("filteredLine.clear")
            }
        }
        .buttonStyle(.plain)
        .filteredLineFont()
        .background(palette.bgSecondary, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
        // The buttons reach past the bar, over the rows below it.
        .zIndex(1)
    }

    /// The word, or its symbol at the largest text sizes, where two words would push Clear off the edge.
    @ViewBuilder
    private var hideLabel: some View {
        if textSize.isAccessibilitySize {
            Image(systemName: "eye.slash")
        } else {
            Text(NSLocalizedString("filtered.hide", comment: "")).fixedSize()
        }
    }
}

private extension View {
    /// On touch a whole 44 pt target that the slim bar is smaller than: the target reaches past the
    /// bar above and below, and both grow with the text.
    @ViewBuilder
    func filteredLineTarget() -> some View {
        #if os(iOS)
        padding(.vertical, Theme.spacing12)
            .frame(minWidth: AstridTokens.Size.Comfortable.hitTarget, minHeight: AstridTokens.Size.Comfortable.hitTarget)
            .contentShape(Rectangle())
            .padding(.vertical, -Theme.spacing8)
        #else
        padding(.vertical, Theme.spacing4)
            .contentShape(Rectangle())
            .macPointingHand()
        #endif
    }

    @ViewBuilder
    func filteredLineFont() -> some View {
        #if os(iOS)
        font(Theme.Typography.footnote())
        #else
        macFont(.callout)
        #endif
    }
}

#if os(iOS)
extension FilteredLineBar {
    /// The bar under a `SurfaceHeader`, at the header's and the rows' margins.
    func underSurfaceHeader() -> some View {
        padding(.horizontal, Theme.spacing8)
            .padding(.top, Theme.spacing8)
            .zIndex(1)
    }
}
#endif
