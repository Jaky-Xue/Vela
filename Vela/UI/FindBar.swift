//
//  FindBar.swift
//  Vela
//
//  Search feedback stays next to the input, while navigation controls keep
//  their positions when they become unavailable.
//

import SwiftUI
import UIKit

// MARK: - Find bar

struct FindBar: View {
    @Binding var query: String
    var result: FindResult
    var onNext: () -> Void
    var onPrevious: () -> Void
    var onClose: () -> Void

    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: BrowserSpacing.compact) {
            HStack(spacing: BrowserSpacing.tight) {
                Image(systemName: "magnifyingglass")
                    .font(BrowserTypography.footnote)
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
                TextField("在页面中查找", text: $query)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isFocused)
                    .onSubmit(onNext)
                if !query.isEmpty {
                    Text(result.displayText)
                        .font(BrowserTypography.caption)
                        .foregroundStyle(result.count == 0 ? BrowserAddressStyle.httpWarning : palette.secondaryText)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, BrowserSpacing.compact)
            .frame(minHeight: BrowserControlSize.touchTarget)
            .background(palette.controlFill, in: Capsule())
            .animation(BrowserMotion.hint(reduceMotion), value: result.count == 0)

            findAction("chevron.up", label: String(localized: "上一个", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), enabled: result.count > 0, action: onPrevious)
            findAction("chevron.down", label: String(localized: "下一个", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), enabled: result.count > 0, action: onNext)
            findAction("xmark", label: String(localized: "关闭查找", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), enabled: true) {
                // Let go of the field first: a still-focused text field kept
                // the keyboard up after the bar itself was gone, which read as
                // the close having done nothing.
                isFocused = false
                onClose()
            }
        }
        .foregroundStyle(palette.primaryText)
        .padding(.horizontal, BrowserSpacing.row)
        .padding(.vertical, BrowserSpacing.tight)
        // The same floating glass as the command bar above it, so opening the
        // find bar reads as one more control arriving in the chrome rather than
        // as a second kind of surface.
        .browserFloatingChrome(
            radius: BrowserRadius.omnibox,
            material: .regularMaterial,
            tintStrength: 0.55,
            elevation: .card
        )
        .luminousSheen(
            shape: RoundedRectangle(cornerRadius: BrowserRadius.omnibox, style: .continuous)
        )
        .onAppear { isFocused = true }
    }

    /// Keep the control's hit area even when the symbol is small.
    private func findAction(
        _ symbol: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: BrowserControlSize.tileSymbol, weight: .semibold))
                .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromeButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : BrowserFeedbackStyle.disabledInk)
        .accessibilityLabel(label)
    }
}
