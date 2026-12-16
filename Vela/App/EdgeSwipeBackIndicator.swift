//
//  EdgeSwipeBackIndicator.swift
//  Vela
//
//  Global edge-swipe-back target model, elastic Liquid Glass edge wave +
//  morphing pill indicator, and interactive predictive-back surface depth.
//

import SwiftUI
import UIKit

// MARK: - Global Edge-Swipe Target

/// What a global left-edge swipe back will execute right now, resolved in
/// strict top-down layer order across the entire browser shell.
enum EdgeSwipeBackTarget: Equatable {
    case closeNovelReader
    case dismissQRScanner
    case dismissTabsOverview
    case dismissSearch
    case dismissFindBar
    case dismissPadSidebar
    case webHistoryBack
    case returnToOpener(String)
    case returnToPage
    case returnToHome

    /// Semantic icon shown inside the elastic glass indicator pill.
    var symbolName: String {
        switch self {
        case .returnToHome:
            return "house.fill"
        case .dismissQRScanner, .dismissFindBar, .dismissSearch:
            return "xmark"
        case .closeNovelReader, .dismissTabsOverview, .dismissPadSidebar,
             .webHistoryBack, .returnToOpener, .returnToPage:
            return "chevron.backward"
        }
    }

    /// Concise contextual label revealed once the swipe crosses the commit threshold.
    var hintTitle: String {
        switch self {
        case .closeNovelReader:
            return String(localized: "退出阅读", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dismissQRScanner:
            return String(localized: "退出扫码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dismissTabsOverview:
            return String(localized: "返回页面", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dismissSearch:
            return String(localized: "取消搜索", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dismissFindBar:
            return String(localized: "关闭查找", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dismissPadSidebar:
            return String(localized: "收起侧栏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .webHistoryBack:
            return String(localized: "上一页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .returnToOpener:
            return String(localized: "原标签页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .returnToPage:
            return String(localized: "回到页面", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .returnToHome:
            return String(localized: "返回主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    /// Leading bezel activation width in points. Surfaces with horizontal
    /// swipes (tab deck, paged reader) use a narrower bezel strip so normal
    /// left/right browsing never collides with back dismissal.
    var edgeWidth: CGFloat {
        switch self {
        case .dismissTabsOverview, .closeNovelReader:
            return 22
        default:
            return 44
        }
    }

    /// Whether this target transforms the base page surface rather than an
    /// upper overlay layer.
    var appliesToBaseContent: Bool {
        switch self {
        case .webHistoryBack, .returnToOpener, .returnToPage, .returnToHome:
            return true
        default:
            return false
        }
    }

    /// Pure top-down priority resolution used by both the shell and unit tests.
    static func resolve(
        hasPresentedSheet: Bool,
        isNovelOpen: Bool,
        isQRScannerOpen: Bool,
        isTabsOverviewOpen: Bool,
        isSearchEditing: Bool,
        isFindBarOpen: Bool,
        isPadSidebarOpen: Bool,
        hasActiveTab: Bool,
        isHome: Bool,
        hasStoredURL: Bool,
        isFailure: Bool,
        canWebGoBack: Bool,
        hasValidOpener: Bool,
        openerTabId: String
    ) -> EdgeSwipeBackTarget? {
        if hasPresentedSheet { return nil }
        if isNovelOpen { return .closeNovelReader }
        if isQRScannerOpen { return .dismissQRScanner }
        if isTabsOverviewOpen { return .dismissTabsOverview }
        if isSearchEditing { return .dismissSearch }
        if isFindBarOpen { return .dismissFindBar }
        if isPadSidebarOpen { return .dismissPadSidebar }
        guard hasActiveTab else { return nil }
        if isHome {
            return hasStoredURL ? .returnToPage : nil
        }
        if canWebGoBack && !isFailure {
            return .webHistoryBack
        }
        if hasValidOpener, !openerTabId.isEmpty {
            return .returnToOpener(openerTabId)
        }
        return .returnToHome
    }
}

// MARK: - Elastic Edge Wave Shape

/// Smooth cubic-Bezier elastic bulge emerging from the left bezel, centered at
/// the user's vertical touch point.
struct EdgeSwipeBackWaveShape: Shape {
    /// 0...1 normalized stretch along the edge.
    var stretch: CGFloat

    var animatableData: CGFloat {
        get { stretch }
        set { stretch = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let clamped = max(0, min(1.25, stretch))
        let midY = rect.midY
        let peakX = rect.width * clamped
        let halfSpan = rect.height * 0.5

        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addCurve(
            to: CGPoint(x: peakX, y: midY),
            control1: CGPoint(x: 0, y: halfSpan * 0.44),
            control2: CGPoint(x: peakX, y: midY - halfSpan * 0.36)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: rect.height),
            control1: CGPoint(x: peakX, y: midY + halfSpan * 0.36),
            control2: CGPoint(x: 0, y: rect.height - halfSpan * 0.44)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Global Edge-Swipe Indicator

/// High-craft Liquid Glass elastic bezel + morphing action pill for global
/// edge-swipe-back. Tracks the user's vertical thumb position, stretches
/// organically out of the screen edge, blooms with accent light when armed,
/// and glides away smoothly on completion.
struct EdgeSwipeBackIndicator: View {
    /// 0...1 rubber-banded intensity driven by drag distance.
    var intensity: CGFloat
    /// Whether releasing now commits the back action.
    var armed: Bool
    /// The release was accepted and the completion impulse is running.
    var isCompleting: Bool
    /// Contextual action being triggered (drives icon and micro-label).
    var target: EdgeSwipeBackTarget
    /// Finger Y coordinate in the shell container's coordinate space.
    var touchY: CGFloat?

    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browserReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geo in
            let height = max(geo.size.height, 320)
            let safeAnchor = min(max(touchY ?? (height * 0.52), 110), height - 110)
            let clamped = max(0, min(1, intensity))
            let waveStretch = isCompleting ? 0.0 : clamped * (armed ? 1.12 : 0.96)
            let pillTravel = isCompleting ? (36 + 18 * clamped) : (10 + 24 * clamped)
            let pillScale: CGFloat = isCompleting ? 0.82 : (armed ? 1.06 : (0.86 + 0.14 * clamped))
            let iconRotation: Double = (reduceMotion || target.symbolName != "chevron.backward")
                ? 0
                : Double((1 - clamped) * -14)

            ZStack(alignment: .topLeading) {
                // 1. Elastic frosted edge curtain anchored flush to the left bezel
                if !reduceMotion {
                    EdgeSwipeBackWaveShape(stretch: waveStretch)
                        .fill(waveFillStyle)
                        .overlay {
                            EdgeSwipeBackWaveShape(stretch: waveStretch)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            .clear,
                                            (armed ? palette.accent : Color.white).opacity(colorScheme == .dark ? 0.48 : 0.72),
                                            .clear
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.9
                                )
                        }
                        .frame(width: 28, height: 184)
                        .shadow(
                            color: (armed ? palette.accent : Color.black).opacity(armed ? 0.24 : 0.10),
                            radius: armed ? 16 : 8,
                            x: 3,
                            y: 0
                        )
                        .offset(x: 0, y: safeAnchor - 92)
                        .opacity(isCompleting ? 0 : min(1, clamped * 2.2))
                }

                // 2. Floating morphing Liquid Glass / Accent action pill
                HStack(spacing: armed ? 6 : 0) {
                    Image(systemName: target.symbolName)
                        .font(.system(size: armed ? 15 : 14, weight: .bold))
                        .foregroundStyle(armed ? palette.onAccent : palette.primaryText)
                        .rotationEffect(.degrees(iconRotation))
                        .frame(width: 22, height: 22)

                    if armed {
                        Text(target.hintTitle)
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.onAccent)
                            .lineLimit(1)
                            .fixedSize()
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .scale(scale: 0.85, anchor: .leading)),
                                    removal: .opacity
                                )
                            )
                    }
                }
                .padding(.horizontal, armed ? 12 : 9)
                .frame(height: 40)
                .background { pillBackground }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            armed
                                ? Color.white.opacity(0.35)
                                : (colorScheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.75)),
                            lineWidth: armed ? 0.85 : 0.75
                        )
                }
                .shadow(
                    color: armed
                        ? palette.accent.opacity(colorScheme == .dark ? 0.46 : 0.34)
                        : Color.black.opacity(colorScheme == .dark ? 0.32 : 0.14),
                    radius: armed ? 16 : 12,
                    x: 2,
                    y: 4
                )
                .scaleEffect(pillScale, anchor: .leading)
                .offset(x: pillTravel, y: safeAnchor - 20)
                .opacity(isCompleting ? 0 : min(1, clamped * 2.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(BrowserMotion.jellyPress(reduceMotion), value: armed)
            .animation(BrowserMotion.hint(reduceMotion), value: isCompleting)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var pillBackground: some View {
        if armed {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            palette.accent,
                            palette.accent.opacity(0.86)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        } else if reduceTransparency {
            Capsule(style: .continuous)
                .fill(palette.card)
        } else {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .fill(palette.surface.opacity(colorScheme == .dark ? 0.32 : 0.56))
                }
        }
    }

    private var waveFillStyle: AnyShapeStyle {
        if armed {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        palette.accent.opacity(0.24),
                        palette.accent.opacity(0.10)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
        if reduceTransparency {
            return AnyShapeStyle(palette.controlFill.opacity(0.92))
        }
        return AnyShapeStyle(
            colorScheme == .dark
                ? Color.white.opacity(0.14)
                : Color.black.opacity(0.08)
        )
    }
}

// MARK: - Interactive Surface Depth Modifier

/// Applies a hardware-accelerated predictive-back surface response during an
/// active edge swipe without ever altering SwiftUI structural view identity
/// (so pooled `WKWebView` instances stay attached with zero teardown).
///
/// Deliberately avoids `.clipShape(...)` and `.shadow(...)` on `content`:
/// shell surfaces such as `contentSurface` are laid out inside the safe area
/// while children like `WebViewHost` extend edge-to-edge via
/// `.ignoresSafeArea(...)`. Clipping or offscreen-shadow-rasterizing this
/// container to its layout bounds slices off the bottom home-indicator strip
/// (as well as top/horizontal safe areas).
struct EdgeSwipeBackSurfaceModifier: ViewModifier {
    var progress: CGFloat
    var isCompleting: Bool
    var reduceMotion: Bool

    func body(content: Content) -> some View {
        let clamped = max(0, min(1, progress))
        // Smooth asymptotic rubber-band curve so the surface yields naturally
        // under the thumb without tearing the document off screen.
        let damped = reduceMotion ? 0 : (1 - exp(-clamped * 2.35))
        let xOffset = reduceMotion
            ? 0
            : (isCompleting ? 42 : damped * 28)
        let scale = reduceMotion
            ? 1.0
            : (isCompleting ? 0.968 : (1.0 - damped * 0.026))
        let shadowOpacity: Double = (!reduceMotion && (damped > 0.004 || isCompleting))
            ? Double(min(0.22, (isCompleting ? 0.16 : damped * 0.20)))
            : 0

        content
            .background(alignment: .leading) {
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.black.opacity(shadowOpacity)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: shadowOpacity > 0 ? 26 : 0)
                .offset(x: shadowOpacity > 0 ? -26 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            // Render-time visual transform rather than layout-level `.scaleEffect`
            // / `.offset`: non-identity layout transforms drop SwiftUI safe-area
            // propagation and shrink `.ignoresSafeArea(.bottom)` children like
            // `WebViewHost` back inside the safe area mid-swipe.
            .visualEffect { view, _ in
                view
                    .scaleEffect(scale, anchor: .trailing)
                    .offset(x: xOffset)
            }
    }
}
