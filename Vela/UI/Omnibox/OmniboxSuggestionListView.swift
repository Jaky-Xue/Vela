//
//  OmniboxSuggestionListView.swift
//  Vela
//
//  The omnibox suggestion card keeps keyboard and touch highlight in the same
//  visual channel and budgets height from the current Dynamic Type metrics.
//
//  The list floats over the page rather than pushing the document down, which is
//  what the iOS omnibox is expected to look like. That is why this file owns its
//  own height budget, its own material and its own disclosure state instead of
//  inheriting them from a layout parent.
//
//  Three behaviours here are called out where they live, because none is implied
//  by the rest of the design: per-section disclosure, long-press delete, and the
//  pop-up engine switcher.
//

import SwiftUI

struct OmniboxSuggestionListView: View {
    var viewModel: OmniboxViewModel
    /// The tallest the card may grow, in points. Injected rather than read from
    /// `UIScreen`, because the shell already knows its own size and a screen
    /// measurement would be wrong inside a sheet on iPad.
    var maxHeight: CGFloat
    /// A private set of suggestions must not send its hosts to a third-party
    /// favicon service.
    var allowsThirdPartyLookup: Bool = true

    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Scaled metrics rather than constants, because the card's height budget is
    /// derived from the row count: if the rows grow with Dynamic Type and the
    /// budget does not, the last row is always half cut off.
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = BrowserMetrics.omniboxRowHeight
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight: CGFloat = BrowserMetrics.omniboxHeaderHeight

    var body: some View {
        if viewModel.groups.isEmpty && viewModel.clipboardHint == nil {
            // Nothing to offer and nothing to paste: an empty card would be a
            // grey rectangle covering the page for no reason.
            EmptyView()
        } else {
            card
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            if let hint = viewModel.clipboardHint {
                pasteRow(hint)
                separator
            }

            if !viewModel.groups.isEmpty {
                suggestionList
            }
        }
        .browserCard(
            material: .regularMaterial,
            radius: BrowserRadius.card,
            elevation: .card,
            tint: palette.card.opacity(colorScheme == .dark ? 0.55 : 0.35)
        )
        .frame(maxWidth: .infinity)
    }

    // MARK: - Sections

    private var suggestionList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // A plain stack, deliberately not lazy: the suggestion set is a
                // few dozen rows at most, and the height below is arithmetic
                // over these pinned rows. A lazy container cannot answer that
                // arithmetic, and its estimate made the layout pass chase its
                // own answer and freeze when the card opened.
                VStack(spacing: 0) {
                    ForEach(viewModel.groups) { group in
                        sectionHeader(group)

                        if !viewModel.isCollapsed(group.section) {
                            ForEach(group.suggestions) { suggestion in
                                row(suggestion)
                                    .id(suggestion.id)

                                if !(group.id == viewModel.groups.last?.id
                                        && suggestion.id == group.suggestions.last?.id) {
                                    separator
                                }
                            }
                        }
                    }
                }
            }
            // The scroll view is given an explicit height instead of being
            // asked for its ideal size. A `ScrollView` inside `fixedSize` has
            // to answer a layout query whose answer depends on the content it
            // is already laying out; on the search page that produced a
            // re-entrant layout pass and froze the app the moment the top bar
            // opened it. The height is arithmetic over the same pinned rows
            // the card draws, so it cannot chase its own layout.
            .frame(height: listHeight, alignment: .top)
            .scrollIndicators(.visible)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: viewModel.highlightedId) { _, id in
                // Keyboard navigation can walk past the card's edge, so the
                // highlighted row is always pulled into view.
                guard let id else { return }
                withAnimation(BrowserMotion.hint(reduceMotion)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    /// The exact height of the rows the card will draw, capped by the shell's
    /// budget. Headers and paused sections are counted the same way the stack
    /// draws them; rows are pinned to `rowHeight`, so this is an exact answer
    /// rather than an estimate.
    private var listHeight: CGFloat {
        var height: CGFloat = 0
        var rows = 0
        for group in viewModel.groups {
            height += headerHeight
            if !viewModel.isCollapsed(group.section) {
                height += CGFloat(group.suggestions.count) * rowHeight
                rows += group.suggestions.count
            }
        }
        // Every row but the last is followed by a 0.5pt separator.
        if rows > 0 { height += CGFloat(rows - 1) * 0.5 }
        let pasteAllowance: CGFloat = viewModel.clipboardHint != nil ? (rowHeight + 0.5) : 0
        return min(height, max(0, maxHeight - pasteAllowance))
    }

    @ViewBuilder
    private func row(_ suggestion: OmniboxSuggestion) -> some View {
        let content = Button {
            viewModel.select(suggestion)
        } label: {
            OmniboxSuggestionRow(
                suggestion: suggestion,
                query: viewModel.text,
                isHighlighted: viewModel.highlightedId == suggestion.id,
                rowHeight: rowHeight,
                allowsThirdPartyLookup: allowsThirdPartyLookup,
                engineLookup: { viewModel.engine(for: $0) }
            )
        }
        .buttonStyle(OmniboxSuggestionPressStyle(isHighlighted: viewModel.highlightedId == suggestion.id))
        .contentShape(Rectangle())
        .accessibilityAddTraits(viewModel.highlightedId == suggestion.id ? .isSelected : [])

        // Long-press menus: re-run the query elsewhere on a search row, delete
        // on a row that came from stored history. (The List this card grew out
        // of offered swipe-to-delete; on the self-sizing stack the long-press
        // menu carries it instead.)
        if suggestion.section.supportsEngineSwitch, viewModel.availableEngines.count > 1 {
            content.contextMenu {
                engineMenu(for: suggestion)
                if suggestion.section.isDeletable {
                    Divider()
                    deleteButton(for: suggestion)
                }
            }
        } else if suggestion.section.isDeletable {
            content.contextMenu {
                deleteButton(for: suggestion)
            }
        } else {
            content
        }
    }

    private func deleteButton(for suggestion: OmniboxSuggestion) -> some View {
        Button(role: .destructive) {
            withAnimation(BrowserMotion.layout(reduceMotion)) {
                viewModel.delete(suggestion)
            }
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func engineMenu(for suggestion: OmniboxSuggestion) -> some View {
        let activeId = viewModel.activeEngine.id
        ForEach(viewModel.selectableEngines) { engine in
            Toggle(isOn: Binding(
                get: { engine.id == activeId },
                set: { _ in viewModel.switchEngine(to: engine) }
            )) {
                SearchEngineMenuLabel(engine: engine)
            }
        }
    }

    // MARK: - Header

    private func sectionHeader(_ group: OmniboxSuggestionGroup) -> some View {
        let collapsed = viewModel.isCollapsed(group.section)
        return Button {
            withAnimation(BrowserMotion.hint(reduceMotion)) {
                viewModel.toggle(group.section)
            }
        } label: {
            HStack(spacing: BrowserSpacing.tight) {
                Image(systemName: group.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 14)

                Text(group.title)
                    .font(.system(size: 12, weight: .semibold))

                Text("\(group.count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(palette.controlFill, in: Capsule())

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
            }
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, BrowserSpacing.regular)
            .frame(height: headerHeight)
            .background(palette.card.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title)，\(group.count) 项")
        .accessibilityHint(collapsed ? String(localized: "展开", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "折叠", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
    }

    // MARK: - Paste

    /// The paste affordance.
    ///
    /// Two parts, because iOS only allows one of them: the row's own label says
    /// what the paste will *do* ("前往" or "搜索"), and the actual work is done
    /// by a `PasteButton`, which is the one control the system grants a
    /// prompt-free pasteboard read to. `PasteButton` always draws the system's
    /// own label — there is no initializer that takes a custom one — so the
    /// trailing button is left at its default size rather than being made to
    /// look like the rest of the row.
    private func pasteRow(_ hint: OmniboxClipboardHint) -> some View {
        HStack(spacing: BrowserSpacing.compact) {
            Image(systemName: hint.symbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 20)

            Text(hint.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)

            Spacer(minLength: BrowserSpacing.tight)

            PasteButton(payloadType: String.self) { (items: [String]) in
                guard let value = items.first else { return }
                viewModel.pasteAndSubmit(value)
            }
            .labelStyle(.titleOnly)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(palette.accent)
        }
        .padding(.horizontal, BrowserSpacing.regular)
        // Pinned rather than `minHeight`: the card's height budget counts every
        // row as exactly `rowHeight`, so a row free to grow past it — a
        // two-line row, or one line at an enlarged text size — overflows the
        // budget and the last row is cut by the card's own bottom edge. The
        // metric scales with Dynamic Type, so the pinned height grows with the
        // text and nothing is squeezed at accessibility sizes.
        .frame(height: rowHeight)
        .contentShape(Rectangle())
    }

    private var separator: some View {
        Rectangle()
            .fill(palette.separator)
            .frame(height: 0.5)
    }
}

// MARK: - Row

/// One suggestion row.
///
/// Split out of the list so it can be rendered on its own in a preview and so
/// the highlight pass runs once per row rather than once per list update.
private struct OmniboxSuggestionPressStyle: ButtonStyle {
    let isHighlighted: Bool
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isHighlighted || configuration.isPressed ? palette.rowHighlight : Color.clear)
            .animation(BrowserMotion.hint(reduceMotion), value: configuration.isPressed)
    }
}

struct OmniboxSuggestionRow: View {
    var suggestion: OmniboxSuggestion
    var query: String
    var isHighlighted: Bool
    var rowHeight: CGFloat
    var allowsThirdPartyLookup: Bool = true
    var engineLookup: (SearchEngineId) -> SearchEngineRecord? = { _ in nil }

    @Environment(\.browserPalette) private var palette

    var body: some View {
        HStack(spacing: BrowserSpacing.compact) {
            leading

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .lineLimit(1)
                if !suggestion.subtitle.isEmpty {
                    Text(subtitle)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: BrowserSpacing.tight)

            if let accessory = suggestion.accessoryText, !accessory.isEmpty {
                Text(accessory)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(palette.controlFill, in: Capsule())
            }
        }
        .padding(.horizontal, BrowserSpacing.regular)
        // Pinned rather than `minHeight`: the card's height budget counts every
        // row as exactly `rowHeight`, so a row free to grow past it — a
        // two-line row, or one line at an enlarged text size — overflows the
        // budget and the last row is cut by the card's own bottom edge. The
        // metric scales with Dynamic Type, so the pinned height grows with the
        // text and nothing is squeezed at accessibility sizes.
        .frame(height: rowHeight)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var leading: some View {
        if suggestion.hasSiteIdentity {
            SiteIconView(
                host: suggestion.host,
                size: 26,
                allowsThirdPartyLookup: allowsThirdPartyLookup
            )
        } else if case let .search(engineId) = suggestion.kind {
            if let engine = engineLookup(engineId) {
                SearchEngineIconView(
                    engine: engine,
                    size: 26,
                    allowsThirdPartyLookup: allowsThirdPartyLookup
                )
            } else {
                SearchEngineIconView(
                    engineId: engineId,
                    size: 26,
                    allowsThirdPartyLookup: allowsThirdPartyLookup
                )
            }
        } else if case .remote = suggestion.kind {
            // The remote group already says which engine it came from; a
            // filled square on every recommendation read as a block of
            // buttons. A plain glyph keeps the group quiet.
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.secondaryText.opacity(0.75))
                .frame(width: 26, height: 26)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.controlFill)
                Image(systemName: suggestion.iconName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
            .frame(width: 26, height: 26)
        }
    }

    /// The title, with every run the user's input matches picked out in the
    /// accent colour.
    private var title: AttributedString {
        OmniboxTextHighlighter.highlighted(
            suggestion.title,
            query: query,
            accent: palette.accent,
            base: palette.primaryText,
            font: BrowserTypography.subheadline,
            highlight: palette.matchHighlight
        )
    }

    private var subtitle: AttributedString {
        OmniboxTextHighlighter.highlighted(
            suggestion.subtitle,
            query: query,
            accent: palette.accent,
            base: palette.secondaryText,
            font: BrowserTypography.caption,
            highlight: palette.matchHighlight
        )
    }
}
