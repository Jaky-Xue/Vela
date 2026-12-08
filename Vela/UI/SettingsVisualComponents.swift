//
//  SettingsVisualComponents.swift
//  Vela
//
//  Tactile, high-contrast visual building blocks for Settings: solid-color CTA
//  buttons, square rounded choice cards, quick toggle tiles, metric badges and
//  status capsules designed to keep preferences intuitive and uncluttered.
//

import SwiftUI
import UIKit

// MARK: - Solid Color Button

enum SettingsSolidButtonTone {
    case accent
    case solid(topHex: UInt32, bottomHex: UInt32)
    case destructive
    case success
    case secondary
}

struct SettingsSolidButton: View {
    @Environment(\.browserPalette) private var palette

    var title: String
    var symbol: String?
    var tone: SettingsSolidButtonTone = .accent
    var isLoading: Bool = false
    var compact: Bool = false
    var action: () -> Void

    var body: some View {
        Button {
            BrowserHaptics.lightImpact()
            action()
        } label: {
            HStack(spacing: 8) {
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
            }
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: .infinity)
            .frame(minHeight: compact ? 42 : 48)
            .padding(.horizontal, 14)
            .background(backgroundFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: shadowColor, radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }

    private var foregroundColor: Color {
        switch tone {
        case .secondary:
            return palette.primaryText
        default:
            return .white
        }
    }

    private var backgroundFill: AnyShapeStyle {
        switch tone {
        case .accent:
            return AnyShapeStyle(LinearGradient(
                colors: [palette.accent, palette.accent.opacity(0.86)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        case let .solid(topHex, bottomHex):
            return AnyShapeStyle(LinearGradient(
                colors: [Color(velaHex: topHex), Color(velaHex: bottomHex)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        case .destructive:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(velaHex: 0xEF4444), Color(velaHex: 0xDC2626)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        case .success:
            return AnyShapeStyle(LinearGradient(
                colors: [Color(velaHex: 0x22C55E), Color(velaHex: 0x16A34A)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        case .secondary:
            return AnyShapeStyle(palette.controlFill)
        }
    }

    private var shadowColor: Color {
        switch tone {
        case .accent: return palette.accent.opacity(0.28)
        case let .solid(_, bottomHex): return Color(velaHex: bottomHex).opacity(0.28)
        case .destructive: return Color(velaHex: 0xDC2626).opacity(0.26)
        case .success: return Color(velaHex: 0x16A34A).opacity(0.26)
        case .secondary: return .clear
        }
    }
}

// MARK: - Square Rounded Choice Card

/// Tactile square/rounded-rectangle selection card replacing multi-line radio
/// lists. Shows a vibrant icon badge (or custom visual), crisp short title, and
/// clear active selection state.
struct SettingsChoiceCard<Graphic: View>: View {
    @Environment(\.browserPalette) private var palette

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
        Button {
            BrowserHaptics.selection()
            action()
        } label: {
            VStack(spacing: 8) {
                graphic()

                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? resolvedAccent : palette.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSelected ? resolvedAccent : palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(
                isSelected
                    ? resolvedAccent.opacity(0.11)
                    : Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSelected ? resolvedAccent : palette.cardStroke,
                        lineWidth: isSelected ? 1.8 : 0.75
                    )
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(resolvedAccent)
                        .background(Circle().fill(Color(uiColor: .secondarySystemGroupedBackground)).padding(2))
                        .padding(7)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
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
        self.accentColor = Color(velaHex: bottomHex)
        self.action = action
        self.graphic = {
            AnyView(
                VibrantIconBadge(
                    symbolName: symbol,
                    topHex: topHex,
                    bottomHex: bottomHex,
                    size: 38,
                    symbolSize: 17,
                    cornerRadius: 11
                )
            )
        }
    }
}

// MARK: - Quick Toggle Tile Card

/// Interactive square-rounded tile that flips a boolean preference on tap with
/// immediate color feedback, avoiding verbose rows.
struct SettingsQuickToggleCard: View {
    @Environment(\.browserPalette) private var palette

    var title: String
    var symbol: String
    var topHex: UInt32
    var bottomHex: UInt32
    var isOn: Bool
    var isDisabled: Bool = false
    var onToggle: () -> Void

    private var activeTint: Color { Color(velaHex: bottomHex) }

    var body: some View {
        Button {
            BrowserHaptics.selection()
            onToggle()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if isOn {
                        VibrantIconBadge(
                            symbolName: symbol,
                            topHex: topHex,
                            bottomHex: bottomHex,
                            size: 34,
                            symbolSize: 15,
                            cornerRadius: 10
                        )
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 34, height: 34)
                            .background(palette.controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Spacer(minLength: 4)

                    Circle()
                        .fill(isOn ? activeTint : palette.secondaryText.opacity(0.25))
                        .frame(width: 8, height: 8)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    Text(isOn ? "已开启" : "已关闭")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isOn ? activeTint : palette.secondaryText)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isOn
                    ? activeTint.opacity(0.10)
                    : Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isOn ? activeTint.opacity(0.65) : palette.cardStroke,
                        lineWidth: isOn ? 1.5 : 0.75
                    )
            }
            .opacity(isDisabled ? 0.45 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

// MARK: - Metric Stat Card

struct SettingsMetricCard: View {
    @Environment(\.browserPalette) private var palette

    var title: String
    var value: String
    var symbol: String
    var topHex: UInt32
    var bottomHex: UInt32

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VibrantIconBadge(
                symbolName: symbol,
                topHex: topHex,
                bottomHex: bottomHex,
                size: 30,
                symbolSize: 13,
                cornerRadius: 9
            )

            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 0.75)
        }
    }
}

// MARK: - Status Capsule

struct SettingsStatusCapsule: View {
    var text: String
    var color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
    }
}

// MARK: - Visual Action Tile (Square Rounded Shortcut)

struct SettingsActionTile: View {
    @Environment(\.browserPalette) private var palette

    var title: String
    var subtitle: String? = nil
    var symbol: String
    var topHex: UInt32
    var bottomHex: UInt32
    var action: () -> Void

    var body: some View {
        Button {
            BrowserHaptics.lightImpact()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                VibrantIconBadge(
                    symbolName: symbol,
                    topHex: topHex,
                    bottomHex: bottomHex,
                    size: 36,
                    symbolSize: 16,
                    cornerRadius: 11
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.cardStroke, lineWidth: 0.75)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
