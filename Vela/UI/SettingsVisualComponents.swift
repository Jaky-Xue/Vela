//
//  SettingsVisualComponents.swift
//  Vela
//
//  Native iOS-inspired visual building blocks for Settings: flat layered
//  buttons (matching UIButton.Configuration), borderless grouped cards with
//  clean accent selection rings, hairline-divided metric strips, soft-tinted
//  action tiles, and icon-led native toggle rows.
//

import SwiftUI
import UIKit

// MARK: - Tactile Press Feedback

/// Subtle physical press feedback for custom Settings cards and buttons,
/// matching native iOS control feel while respecting Reduce Motion.
struct SettingsPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.975
    var pressedOpacity: Double = 0.86

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(BrowserMotion.press(reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - Solid & Tinted Button

enum SettingsSolidButtonTone {
    /// Flat solid theme accent fill with contrast-checked foreground.
    case accent
    /// Soft theme-tinted fill with theme-accent foreground (UIButton.Configuration.tinted).
    case tinted
    /// Flat single-color fill kept for source compatibility (no gradient, no glow).
    case solid(topHex: UInt32, bottomHex: UInt32)
    /// Prominent flat system red for high-intent destructive actions.
    case destructive
    /// Soft red-tinted fill for standard destructive actions (e.g. Sign Out, Remove).
    case destructiveTinted
    /// Flat system green for positive confirmation states.
    case success
    /// Neutral iOS gray fill (UIButton.Configuration.gray).
    case secondary
}

struct SettingsSolidButton: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var title: String
    var symbol: String? = nil
    var tone: SettingsSolidButtonTone = .accent
    var isLoading: Bool = false
    var compact: Bool = false
    var action: () -> Void

    var body: some View {
        Button {
            BrowserHaptics.lightImpact()
            action()
        } label: {
            HStack(spacing: 7) {
                if isLoading {
                    ProgressView()
                        .tint(foregroundColor)
                        .controlSize(.small)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 14 : 15, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 14 : 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: .infinity)
            .frame(minHeight: compact ? 42 : 48)
            .padding(.horizontal, 14)
            .background(
                backgroundColor,
                in: RoundedRectangle(cornerRadius: compact ? 12 : 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: compact ? 12 : 14, style: .continuous))
        }
        .buttonStyle(SettingsPressButtonStyle())
        .disabled(isLoading)
    }

    private var foregroundColor: Color {
        switch tone {
        case .accent:
            return palette.onAccent
        case .tinted:
            return palette.accent
        case .destructiveTinted:
            return Color(uiColor: .systemRed)
        case .secondary:
            return palette.primaryText
        case .destructive, .success, .solid:
            return .white
        }
    }

    private var backgroundColor: Color {
        switch tone {
        case .accent:
            return palette.accent
        case .tinted:
            return palette.accent.opacity(colorScheme == .dark ? 0.18 : 0.10)
        case let .solid(_, bottomHex):
            return Color(velaHex: bottomHex)
        case .destructive:
            return Color(uiColor: .systemRed)
        case .destructiveTinted:
            return Color(uiColor: .systemRed).opacity(colorScheme == .dark ? 0.18 : 0.10)
        case .success:
            return Color(uiColor: .systemGreen)
        case .secondary:
            return Color(uiColor: .tertiarySystemFill)
        }
    }
}

// MARK: - Selection Choice Card (iOS Display & Brightness Ring Style)

/// Borderless grouped selection card inspired by iOS Settings visual pickers.
/// Unselected cards rest cleanly on the grouped canvas without borders or dots;
/// selected cards highlight with a crisp 2pt accent ring and accent title.
struct SettingsChoiceCard<Graphic: View>: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var title: String
    var badge: String? = nil
    var isSelected: Bool
    var accentColor: Color? = nil
    var action: () -> Void
    @ViewBuilder var graphic: () -> Graphic

    private var resolvedAccent: Color {
        accentColor ?? palette.accent
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button {
            BrowserHaptics.selection()
            action()
        } label: {
            VStack(spacing: 8) {
                graphic()

                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? resolvedAccent : palette.primaryText)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.8)

                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(isSelected ? resolvedAccent.opacity(0.85) : palette.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(resolvedAccent, lineWidth: 2)
                } else if contrast == .increased {
                    shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                }
            }
            .animation(BrowserMotion.press(reduceMotion), value: isSelected)
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension SettingsChoiceCard where Graphic == AnyView {
    init(
        title: String,
        badge: String? = nil,
        symbol: String,
        topHex: UInt32,
        bottomHex: UInt32,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.badge = badge
        self.isSelected = isSelected
        self.accentColor = nil
        self.action = action
        self.graphic = {
            AnyView(
                SettingsChoiceSymbolDisc(
                    symbol: symbol,
                    isSelected: isSelected
                )
            )
        }
    }
}

private struct SettingsChoiceSymbolDisc: View {
    @Environment(\.browserPalette) private var palette
    var symbol: String
    var isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(isSelected ? palette.accent : Color(uiColor: .tertiarySystemFill))
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isSelected ? palette.onAccent : palette.secondaryText)
        }
        .frame(width: 38, height: 38)
        .accessibilityHidden(true)
    }
}

// MARK: - Solid Selection Chip (Dotless Multi-Select / Retention Pill)

struct SettingsSelectionChip: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var title: String
    var isSelected: Bool
    var isDisabled: Bool = false
    var action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button {
            BrowserHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? palette.onAccent : palette.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 40)
                .padding(.horizontal, 8)
                .background(
                    isSelected ? palette.accent : Color(uiColor: .secondarySystemGroupedBackground),
                    in: shape
                )
                .overlay {
                    if !isSelected && contrast == .increased {
                        shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                    }
                }
                .animation(BrowserMotion.press(reduceMotion), value: isSelected)
                .contentShape(shape)
        }
        .buttonStyle(SettingsPressButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Native Icon-Led Toggle Row

/// Native iOS Settings grouped toggle row with a clean circular soft-tinted
/// symbol and an optional concise subtitle explaining the setting's effect.
struct SettingsToggleRow: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    var tint: Color? = nil
    @Binding var isOn: Bool
    var isDisabled: Bool = false

    private var iconTint: Color { tint ?? palette.accent }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let symbol {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(iconTint.opacity(colorScheme == .dark ? 0.18 : 0.10))
                        Image(systemName: symbol)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(iconTint)
                    }
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(palette.primaryText)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .tint(palette.accent)
        .disabled(isDisabled)
    }
}

// MARK: - Control Center Style Quick Toggle Card (Dotless)

/// Dotless, borderless iOS Control Center / HomeKit style toggle tile:
/// crisp white card when off, flat solid theme-accent card when on.
struct SettingsQuickToggleCard: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    var title: String
    var symbol: String
    var topHex: UInt32 = 0
    var bottomHex: UInt32 = 0
    var isOn: Bool
    var isDisabled: Bool = false
    var onToggle: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button {
            BrowserHaptics.selection()
            onToggle()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isOn ? palette.onAccent.opacity(0.20) : Color(uiColor: .tertiarySystemFill))
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isOn ? palette.onAccent : palette.secondaryText)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isOn ? palette.onAccent : palette.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    Text(isOn ? String(localized: "已开启", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "已关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isOn ? palette.onAccent.opacity(0.82) : palette.secondaryText)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isOn ? palette.accent : Color(uiColor: .secondarySystemGroupedBackground),
                in: shape
            )
            .overlay {
                if !isOn && contrast == .increased {
                    shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                }
            }
            .opacity(isDisabled ? 0.45 : 1)
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressButtonStyle())
        .disabled(isDisabled)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Unified Metric Strip (Apple Storage / Health Style)

struct SettingsMetricItem: Identifiable {
    let id: String
    let title: String
    let value: String
    var accent: Color? = nil

    init(id: String? = nil, title: String, value: String, accent: Color? = nil) {
        self.id = id ?? title
        self.title = title
        self.value = value
        self.accent = accent
    }
}

/// Single clean grouped card dividing key counts with subtle vertical hairlines.
struct SettingsMetricStrip: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    var items: [SettingsMetricItem]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Color(uiColor: .separator).opacity(0.55))
                        .frame(width: 0.5, height: 34)
                }

                VStack(spacing: 4) {
                    Text(item.value)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(item.accent ?? palette.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text(item.title)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 6)
                .accessibilityElement(children: .combine)
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
        .overlay {
            if contrast == .increased {
                shape.strokeBorder(palette.cardStroke, lineWidth: 1)
            }
        }
    }
}

// MARK: - Status Capsule (Restrained iOS Pill)

struct SettingsStatusCapsule: View {
    @Environment(\.colorScheme) private var colorScheme

    var text: String
    var color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
    }
}

// MARK: - Visual Action Tile (Borderless iOS Card)

struct SettingsActionTile: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var title: String
    var subtitle: String? = nil
    var symbol: String
    var tint: Color
    var action: () -> Void

    init(
        title: String,
        subtitle: String? = nil,
        symbol: String,
        tint: Color,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.action = action
    }

    init(
        title: String,
        subtitle: String? = nil,
        symbol: String,
        topHex: UInt32,
        bottomHex: UInt32,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = Color(velaHex: bottomHex)
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button {
            BrowserHaptics.lightImpact()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    ZStack {
                        Circle()
                            .fill(tint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    .frame(width: 34, height: 34)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                        .padding(.top, 2)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressButtonStyle())
    }
}

// MARK: - Subtle Status Dot

/// Quiet semantic indicator dot used beside trailing status text in Settings rows.
struct SettingsStatusDot: View {
    var color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}

// MARK: - Quick Control Pill (Settings Root Strip)

/// Compact interactive pill for 1-tap toggles at the top of Settings.
struct SettingsQuickSwitchPill: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var title: String
    var symbol: String
    var isOn: Bool
    var activeColor: Color? = nil
    var action: () -> Void

    private var resolvedActive: Color { activeColor ?? palette.accent }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        Button {
            BrowserHaptics.selection()
            action()
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(
                            isOn
                                ? Color.white.opacity(0.22)
                                : Color(uiColor: .tertiarySystemFill)
                        )
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isOn ? .white : palette.secondaryText)
                }
                .frame(width: 32, height: 32)

                Text(title)
                    .font(.system(size: 11.5, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? .white : palette.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background(
                isOn
                    ? resolvedActive
                    : Color(uiColor: .secondarySystemGroupedBackground),
                in: shape
            )
            .overlay {
                if !isOn && contrast == .increased {
                    shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                }
            }
            .animation(BrowserMotion.press(reduceMotion), value: isOn)
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(isOn ? String(localized: "已开启", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "已关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
    }
}

// MARK: - Icon-Led Picker Row

/// Native iOS grouped Picker row paired with the same 30×30 soft-tinted
/// squircle symbol used by `SettingsToggleRow`, unifying all form controls.
struct SettingsPickerRow<SelectionValue: Hashable, Options: View>: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var title: String
    var subtitle: String? = nil
    var symbol: String
    var tint: Color? = nil
    @Binding var selection: SelectionValue
    var isDisabled: Bool = false
    @ViewBuilder var options: () -> Options

    private var iconTint: Color { tint ?? palette.accent }

    var body: some View {
        Picker(selection: $selection) {
            options()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(iconTint.opacity(colorScheme == .dark ? 0.18 : 0.10))
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(iconTint)
                }
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(palette.primaryText)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .pickerStyle(.menu)
        .tint(palette.accent)
        .disabled(isDisabled)
    }
}

// MARK: - Empty State Row

/// Clean centered empty state card for Settings subpages with no items yet.
struct SettingsEmptyStateView: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var symbol: String
    var title: String
    var subtitle: String? = nil
    var tint: Color? = nil

    private var iconTint: Color { tint ?? palette.accent }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(iconTint.opacity(colorScheme == .dark ? 0.16 : 0.09))
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(iconTint)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.primaryText)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
    }
}
