//
//  BrowserComponents.swift
//  Vela
//
//  Shared list rows, empty states and collapsible sections keep repeated
//  controls aligned as text grows.
//

import SwiftUI
import UIKit

/// Keeps metadata below the title and lets the caller supply the existing
/// navigation or selection control. Decorative leading ink stays silent.
struct BrowserListRow<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    var highlightedTitle: AttributedString? = nil
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.browserPalette) private var palette

    var body: some View {
        HStack(spacing: BrowserSpacing.row) {
            leading().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: BrowserSpacing.hairline) {
                Text(highlightedTitle ?? AttributedString(title)).font(BrowserTypography.body)
                    .foregroundStyle(palette.primaryText)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(BrowserTypography.footnote)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .frame(minHeight: BrowserControlSize.touchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The selection mark is visible independently of accent color. The caller
/// owns the option's action and its availability.
struct OptionCardRow: View {
    let title: String
    let subtitle: String?
    let symbol: String
    let isSelected: Bool
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BrowserRadius.chip, style: .continuous)
        BrowserListRow(title: title, subtitle: subtitle) {
            Image(systemName: symbol)
                .symbolVariant(isSelected ? .fill : .none)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: BrowserControlSize.tileSymbol, weight: .semibold))
                .foregroundStyle(isSelected ? palette.onAccent : palette.accent)
                .frame(width: BrowserControlSize.iconTile, height: BrowserControlSize.iconTile)
                .background {
                    if isSelected {
                        shape.fill(
                            LinearGradient(
                                colors: [palette.accent, palette.accent.opacity(0.84)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    } else {
                        shape.fill(palette.accent.opacity(colorScheme == .dark ? 0.18 : 0.11))
                    }
                }
                .overlay {
                    shape
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.24) : palette.accent.opacity(0.22),
                            lineWidth: 0.5
                        )
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: isSelected ? palette.accent.opacity(0.28) : .clear,
                    radius: 3,
                    y: 1.5
                )
        } trailing: {
            Image(systemName: "checkmark")
                .font(BrowserTypography.footnote.weight(.bold))
                .foregroundStyle(palette.accent)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Empty states
/// The one empty-state component. Every list that can be empty uses this, so
/// "no bookmarks", "no history" and "no downloads" cannot drift apart.
///
/// `ContentUnavailableView` rather than a hand-built stack: it already handles
/// Dynamic Type and the centred alignment inside a scroll view. The icon sits
/// on a soft accent badge instead of standing alone as a grey glyph — an empty
/// surface is the first thing a new user sees, and one lit element gives the
/// space a subject without adding a sentence.
struct EmptyState: View {
    var systemImage: String
    var title: String
    /// The one supporting line. Optional: an empty state whose title already
    /// says everything (or whose action button does) does not need to explain
    /// itself twice.
    var message: String
    /// An optional primary action, e.g. "新建标签页" on an empty tab list.
    var actionTitle: String?
    var action: (() -> Void)?

    @Environment(\.browserPalette) private var palette

    init(
        systemImage: String,
        title: String,
        message: String = "",
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        ContentUnavailableView {
            VStack(spacing: BrowserSpacing.row) {
                AccentGlyphBadge(systemImage: systemImage)

                Text(title)
                    .font(BrowserTypography.headline)
                    .foregroundStyle(palette.primaryText)
            }
        } description: {
            if !message.isEmpty {
                Text(message)
                    .font(BrowserTypography.subheadline)
                    .lineSpacing(BrowserTypography.readingLineSpacing)
                    .foregroundStyle(palette.secondaryText)
            }
        } actions: {
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .frame(minHeight: BrowserControlSize.touchTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
            }
        }
    }
}

/// The icon badge the empty and error surfaces share: a light glyph on a soft
/// accent disc.
///
/// One lit element gives an otherwise empty surface a subject, and reusing it
/// is what keeps "no downloads", "connection failed" and the blank start page
/// reading as one family rather than three unrelated illustrations.
struct AccentGlyphBadge: View {
    var systemImage: String
    var size: CGFloat = BrowserControlSize.emptyBadge
    var iconSize: CGFloat = BrowserControlSize.emptySymbol

    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: iconSize, weight: .semibold))
            .symbolVariant(.fill)
            .foregroundStyle(palette.onAccent)
            .frame(width: size, height: size)
            .background {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                palette.accent,
                                palette.accent.opacity(0.78)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .overlay {
                Circle()
                    .strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.24 : 0.34),
                        lineWidth: 1
                    )
            }
            .shadow(
                color: palette.accent.opacity(colorScheme == .dark ? 0.42 : 0.28),
                radius: 12,
                y: 6
            )
            .accessibilityHidden(true)
    }
}

/// A placeholder for an existing first-load state, with a silent visual
/// placeholder and one accessibility label for the entire region.
struct LoadingState: View {
    let label: String
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let animates = !reduceMotion && scenePhase == .active
        HStack(spacing: BrowserSpacing.row) {
            RoundedRectangle(cornerRadius: BrowserRadius.chip, style: .continuous)
                .frame(width: BrowserControlSize.iconTile, height: BrowserControlSize.iconTile)
            VStack(alignment: .leading, spacing: BrowserSpacing.inline) {
                Capsule().frame(height: BrowserSpacing.inline)
                Capsule().frame(width: BrowserSpacing.page, height: BrowserSpacing.tight)
            }
        }
        .foregroundStyle(palette.controlFill)
        .padding(BrowserSpacing.row)
        .phaseAnimator(animates ? [false, true] : [false]) { content, phase in
            content.opacity(phase ? BrowserFeedbackStyle.placeholderPulse : BrowserFeedbackStyle.placeholderRest)
        } animation: { _ in BrowserMotion.loading(reduceMotion) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// A success acknowledgement has no action. Keep the presentation in its
/// originating screen so it cannot cover a different sheet after dismissal.
struct BrowserToast: View {
    let message: String
    @Environment(\.browserPalette) private var palette

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(BrowserTypography.callout.weight(.medium))
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, BrowserSpacing.regular)
            .padding(.vertical, BrowserSpacing.row)
            .browserFloatingChrome(radius: BrowserRadius.floating, interactive: false)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

extension View {
    func browserToast(_ message: Binding<String?>) -> some View {
        modifier(BrowserToastPresentation(message: message))
    }
}

private struct BrowserToastPresentation: ViewModifier {
    @Binding var message: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    BrowserToast(message: message)
                        .padding(BrowserSpacing.regular)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(BrowserMotion.notice(reduceMotion), value: message)
            .task(id: message) {
                guard let current = message else { return }
                AccessibilityNotification.Announcement(current).post()
                do {
                    try await Task.sleep(for: BrowserFeedbackStyle.toastDuration)
                } catch {
                    return
                }
                if message == current { message = nil }
            }
    }
}

/// Feedback belongs to a committed action or a newly reached threshold.
@MainActor
enum BrowserHaptics {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func lightImpact() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - Collapsible sections

/// A section header that folds its content away, with the count and the chevron
/// on the trailing edge.
///
/// The surfaces here have more to show than fits, so the header is a control
/// rather than a label: everything below the first fold is one tap away.
struct CollapsibleSectionHeader: View {
    var title: String
    var systemImage: String?
    var count: Int?
    /// An ink override for a header drawn on something other than a palette
    /// surface — the home's custom picture.
    var tint: Color?
    var isExpanded: Bool
    var onToggle: () -> Void

    @Environment(\.browserPalette) private var palette

    init(
        title: String,
        systemImage: String? = nil,
        count: Int? = nil,
        tint: Color? = nil,
        isExpanded: Bool,
        onToggle: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.count = count
        self.tint = tint
        self.isExpanded = isExpanded
        self.onToggle = onToggle
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: BrowserSpacing.tight) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(BrowserTypography.caption.weight(.semibold))
                }

                Text(title)
                    .font(BrowserTypography.footnote.weight(.semibold))

                if let count {
                    Text("\(count)")
                        .font(BrowserTypography.caption.weight(.medium))
                        .monospacedDigit()
                        .padding(.horizontal, BrowserSpacing.tight)
                        .padding(.vertical, BrowserSpacing.hairline)
                        .background(palette.controlFill, in: Capsule())
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(BrowserTypography.caption.weight(.bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .foregroundStyle(tint ?? palette.secondaryText)
            .frame(minHeight: BrowserControlSize.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title)，\($0) 项" } ?? title)
        .accessibilityHint(isExpanded ? String(localized: "折叠", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "展开", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
    }
}
