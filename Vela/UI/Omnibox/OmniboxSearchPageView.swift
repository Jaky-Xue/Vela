//
//  OmniboxSearchPageView.swift
//  Vela
//
//  The full-screen search surface preserves the pinned keyboard geometry
//  while leaving full touch targets around the editable address.
//
//  A dedicated page rather than a card over the current one: the page the user
//  was reading has nothing to do with the query they are about to type, and
//  covering it completely — the way the reference browsers do — is what makes
//  the session feel like a place rather than an interruption. The field sits at
//  the top, directly under the status bar, so the suggestion list gets all the
//  space above the keyboard; the engine badge on its leading edge is the
//  switcher: one tap, one menu, every engine.
//

import SwiftUI

struct OmniboxSearchPageView: View {
    var viewModel: OmniboxViewModel
    /// The keyboard's current occlusion, so the page's content ends at the
    /// keyboard's top edge instead of under it.
    var keyboardHeight: CGFloat
    /// The tallest the suggestion list may grow.
    var cardMaxHeight: CGFloat
    /// The gap between the top of the screen and the field, computed by the
    /// shell from the real screen geometry.
    var topGap: CGFloat
    /// The part of the window below this page — the home-indicator strip when
    /// the page sits inside the safe area. The keyboard's occlusion is measured
    /// from the window's bottom, so this much of it is already below the page.
    var bottomGap: CGFloat = 0

    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The field is an overlay pinned to the top gap, and the list begins
        // below a spacer of exactly its height. The previous top-aligned stack
        // could still let a tall list displace the field when the keyboard
        // changed the proposed height; an overlay cannot be displaced by its
        // sibling. This is the layout that must hold on every keyboard shape,
        // including the floating iPad keyboard in the report.
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: topGap + BrowserChrome.barHeight + 14)

                if cardMaxHeight > 0 {
                    OmniboxSuggestionListView(
                        viewModel: viewModel,
                        maxHeight: cardMaxHeight,
                        allowsThirdPartyLookup: viewModel.activePrivacyMode != .private
                    )
                    .padding(.horizontal, BrowserChrome.sideInset)
                    .opacity(viewModel.text.isEmpty && viewModel.groups.isEmpty ? 0 : 1)
                    .transition(reduceMotion ? .opacity : .offset(y: BrowserSpacing.tight).combined(with: .opacity))
                }

                Spacer(minLength: 0)
            }
            // The list column, not the page, ends above a docked keyboard.
            // The field is an overlay and never moves with the keyboard.
            .padding(.bottom, max(0, keyboardHeight - bottomGap))

            fieldRowInGlassContainer
                .padding(.top, topGap)
                .zIndex(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The field is painted over whatever page happens to be behind the
        // shell, so a veil over that page would just be the page's colour at
        // 90% opacity. The search page draws the ambient field itself instead,
        // which is what makes it match the rest of the app on every site.
        .background { AmbientBackgroundView() }
    }

    /// The field is one glass control, not a coordinated group. Keeping it out
    /// of a `GlassEffectContainer` avoids the container's size negotiation on
    /// the search page; the field's own floating chrome already supplies the
    /// glass, and the field is pinned as an overlay above the list.
    private var fieldRowInGlassContainer: some View {
        fieldRow
    }

    /// The field, with the engine switcher on its leading edge and the way out
    /// on its trailing edge.
    private var fieldRow: some View {
        ZStack {
            // The bridged UITextField reports an intrinsic width and will
            // otherwise claim the whole row. Give it the middle by padding,
            // and paint the two fixed controls over the ends.
            OmniboxTextField(
                text: Binding(
                    get: { viewModel.text },
                    set: { viewModel.setText($0) }
                ),
                isEditing: viewModel.isEditing,
                placeholder: String(localized: "搜索或输入网址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                onSubmit: { viewModel.submit() },
                onMoveHighlight: { viewModel.moveHighlight(by: $0) },
                onEscape: { viewModel.cancel() },
                onBeginEditing: { viewModel.beginEditing() },
                grabsFocus: true,
                palette: palette,
                colorScheme: colorScheme
            )
            .padding(.leading, BrowserControlSize.touchTarget + BrowserSpacing.inline)
            .padding(.trailing, BrowserControlSize.touchTarget + BrowserSpacing.inline
                + (viewModel.text.isEmpty ? 0 : BrowserControlSize.touchTarget))

            HStack(spacing: 0) {
                engineSwitcher

                Spacer(minLength: 0)

                if !viewModel.text.isEmpty {
                    Button {
                        viewModel.setText("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: BrowserControlSize.inlineSymbol))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除")
                    .transition(.opacity)
                }

                Button("取消") { viewModel.cancel() }
                    .font(BrowserTypography.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: BrowserControlSize.touchTarget, minHeight: BrowserControlSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, BrowserSpacing.inline)
        }
        .frame(height: BrowserChrome.barHeight)
        .browserSearchField()
        .padding(.horizontal, BrowserChrome.sideInset)
        .animation(BrowserMotion.hint(reduceMotion), value: viewModel.text.isEmpty)
    }

    /// The active engine's brand icon; tapping it opens the engine menu.
    /// Switching here re-aims the query the user is about to type, which is the
    /// moment the choice actually matters.
    private var engineSwitcher: some View {
        let engines = viewModel.selectableEngines
        let active = viewModel.activeEngine
        return Menu {
            ForEach(engines) { engine in
                Toggle(isOn: Binding(
                    get: { engine.id == active.id },
                    set: { _ in viewModel.switchEngine(to: engine) }
                )) {
                    SearchEngineMenuLabel(engine: engine)
                }
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                SearchEngineIconView(
                    engine: active,
                    size: 28,
                    allowsThirdPartyLookup: viewModel.activePrivacyMode != .private
                )

                if engines.count > 1 {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                        .frame(width: 13, height: 13)
                        .background(palette.card, in: Circle())
                        .overlay {
                            Circle()
                                .strokeBorder(palette.cardStroke, lineWidth: 0.5)
                        }
                        .offset(x: 3, y: 2)
                }
            }
            .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("搜索引擎，当前 \(active.name)")
    }
}
