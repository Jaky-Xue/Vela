//
//  BrowserWelcomeView.swift
//  Vela
//
//  Refactored interactive onboarding tour showcasing crisp iPhone & iPad
//  captures inside a studio device stage with 8 bespoke choreographed
//  animations matching Vela's live Liquid Glass UI, large tab deck, and
//  global edge-swipe-back physics.
//

import SwiftUI
import UIKit

/// A self-contained tour: demonstrations never navigate or change preferences.
struct BrowserWelcomeView: View {
    static let completionKey = "org.vela.browser.welcome-completed"
    static let firstGestureStep = 5
    static let stepCount = 8

    var onFinish: () -> Void
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var step = 0
    @State private var transitionDirection: Int = 1
    private let layout: InterfaceLayoutMode

    init(initialStep: Int = 0, layout: InterfaceLayoutMode = .automatic, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        self.layout = layout
        _step = State(initialValue: min(Self.stepCount - 1, max(0, initialStep)))
    }

    private let titles = [
        String(localized: "从一次搜索开始", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "丝滑大卡片标签总览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "收藏与书签随手整理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "无痕浏览与隐私保护", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "把 Vela 调成你的样子", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "手势收起与唤回工具栏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "轻拖工具栏直达主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "全局边缘侧滑返回", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    ]

    private var descriptions: [String] { [
        String(localized: "轻点地址栏即可输入关键词或网址；轻点左侧搜索引擎图标，随时切换本次使用的搜索引擎。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "左右流畅滑动浏览大卡片标签页；像清理后台一样直接上滑即可丝滑关闭，长按卡片可拖动排序。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "在菜单里将常看网页存入书签或固定到主页；长按收藏项弹出编辑菜单，直接拖动即可换位排序。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "随时在菜单开启无痕模式，浏览记录与站点数据完全隔离；在设置中还可精细管理广告拦截与安全 DNS。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "进入设置自由搭配主题配色、流光背景与工具栏布局，让每一处液态玻璃与细节都契合你的习惯。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        usesTopToolbar
            ? String(localized: "向上拖动顶部工具栏即可收起，向上滚动页面即可唤回。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            : String(localized: "向下拖动底部工具栏即可收起，向上滚动页面即可唤回。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        usesTopToolbar
            ? String(localized: "向下拖动顶部工具栏，看到返回主页提示时松手。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            : String(localized: "向上拖动底部工具栏，看到返回主页提示时松手。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
        String(localized: "在浏览器任意界面从屏幕左边缘向右轻滑，伴随弹性液态玻璃动效返回上一页、主页或优雅关闭当前层。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    ] }

    private var actionBadges: [(symbol: String, label: String)] { [
        ("magnifyingglass", String(localized: "轻点地址栏 · 切换引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        ("rectangle.stack", String(localized: "左右切换 · 上滑关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        ("bookmark.fill", String(localized: "长按编辑 · 拖动排序", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        ("eyeglasses", String(localized: "隐私隔离 · 无痕浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        ("paintpalette.fill", String(localized: "多套主题 · 自由定制", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        (usesTopToolbar ? "arrow.up.circle.fill" : "arrow.down.circle.fill", usesTopToolbar ? String(localized: "向上轻拖收起", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "向下轻拖收起", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        (usesTopToolbar ? "arrow.down.circle.fill" : "arrow.up.circle.fill", usesTopToolbar ? String(localized: "向下轻拖回主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "向上轻拖回主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)),
        ("chevron.backward.circle.fill", String(localized: "全局左边缘侧滑", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
    ] }

    private var usesTopToolbar: Bool {
        switch layout {
        case .phone: return false
        case .pad: return true
        case .automatic: return UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 520 && proxy.size.width > proxy.size.height
            Group {
                if compact {
                    compactLayout
                } else {
                    regularLayout(viewportHeight: proxy.size.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { AmbientBackgroundView() }
        .foregroundStyle(palette.primaryText)
        .tint(palette.accent)
        .simultaneousGesture(stepSwipeGesture)
    }

    // MARK: - Layouts

    private func regularLayout(viewportHeight: CGFloat) -> some View {
        let stageHeight = min(
            usesTopToolbar ? 448 : 374,
            max(250, viewportHeight * (usesTopToolbar ? 0.44 : 0.43))
        )
        return VStack(spacing: 0) {
            header

            ScrollView {
                VStack(spacing: 22) {
                    illustration(compact: false, height: stageHeight)
                        .frame(maxWidth: usesTopToolbar ? 580 : 364)
                        .padding(.top, 8)
                        .accessibilityHidden(true)

                    copy(compact: false)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactLayout: some View {
        VStack(spacing: 0) {
            header

            HStack(alignment: .center, spacing: 24) {
                illustration(compact: true, height: 226)
                    .frame(maxWidth: 326)
                    .accessibilityHidden(true)

                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    ViewThatFits(in: .vertical) {
                        copy(compact: true)
                            .fixedSize(horizontal: false, vertical: true)
                        ScrollView {
                            copy(compact: true)
                        }
                    }
                    Spacer(minLength: 6)
                    pager
                    primaryButton(minHeight: 44)
                    backButton
                }
                .frame(maxWidth: 400)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accent)
                Text("Vela · 使用指南")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText.opacity(0.86))
                Text("\(step + 1)/\(Self.stepCount)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(palette.controlFill.opacity(0.75), in: Capsule())
            }
            Spacer()
            Button("跳过", action: onFinish)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .background(palette.controlFill.opacity(0.55), in: Capsule())
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func copy(compact: Bool) -> some View {
        let badge = actionBadges[step]
        return VStack(spacing: compact ? 7 : 11) {
            HStack(spacing: 6) {
                Image(systemName: badge.symbol)
                    .font(.caption2.weight(.bold))
                Text(badge.label)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(palette.accent.opacity(0.12), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(palette.accent.opacity(0.22), lineWidth: 0.6)
            }

            Text(titles[step])
                .font(compact ? .title3.bold() : .title2.bold())
                .accessibilityAddTraits(.isHeader)

            Text(descriptions[step])
                .font(compact ? .footnote : .subheadline)
                .foregroundStyle(palette.secondaryText)
                .lineSpacing(compact ? 2.5 : 4.5)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: compact ? 400 : 440)
        .id(step)
        .transition(stepTransition)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            pager
            primaryButton(minHeight: 52)
            backButton
        }
        .frame(maxWidth: 360)
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
    }

    private var pager: some View {
        HStack(spacing: 7) {
            ForEach(0..<titles.count, id: \.self) { index in
                Button {
                    jumpToStep(index)
                } label: {
                    Capsule()
                        .fill(index == step ? palette.accent : palette.secondaryText.opacity(0.22))
                        .frame(width: index == step ? 28 : 7, height: 7)
                }
                .buttonStyle(.plain)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(step + 1) 步，共 \(titles.count) 步")
    }

    private func primaryButton(minHeight: CGFloat) -> some View {
        let isLast = step == titles.count - 1
        return Button {
            if isLast { onFinish() }
            else { changeStep(by: 1) }
        } label: {
            HStack(spacing: 7) {
                Text(isLast ? String(localized: "开始浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "下一步", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                    .font(.headline)
                Image(systemName: isLast ? "sparkles" : "arrow.right")
                    .font(.subheadline.weight(.bold))
            }
            .foregroundStyle(palette.onAccent)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(
                LinearGradient(
                    colors: [palette.accent, palette.accent.opacity(0.86)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(0.26), lineWidth: 0.7)
            }
            .shadow(color: palette.accent.opacity(colorScheme == .dark ? 0.36 : 0.24), radius: 14, y: 6)
        }
        .buttonStyle(JellyPressButtonStyle())
    }

    private var backButton: some View {
        Button("上一步") { changeStep(by: -1) }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.secondaryText)
            .frame(minHeight: 32)
            .disabled(step == 0)
            .opacity(step == 0 ? 0 : 1)
            .accessibilityHidden(step == 0)
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let insertionEdge: Edge = transitionDirection >= 0 ? .trailing : .leading
        let removalEdge: Edge = transitionDirection >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.96)),
            removal: .move(edge: removalEdge)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.98))
        )
    }

    private var stepSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 36, coordinateSpace: .local)
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                if value.translation.width < -48, step < titles.count - 1 {
                    changeStep(by: 1)
                } else if value.translation.width > 48, step > 0 {
                    changeStep(by: -1)
                }
            }
    }

    private func changeStep(by delta: Int) {
        let next = min(titles.count - 1, max(0, step + delta))
        guard next != step else { return }
        transitionDirection = delta >= 0 ? 1 : -1
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
            step = next
        }
    }

    private func jumpToStep(_ index: Int) {
        let clamped = min(titles.count - 1, max(0, index))
        guard clamped != step else { return }
        transitionDirection = clamped > step ? 1 : -1
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
            step = clamped
        }
    }

    private func illustration(compact: Bool, height: CGFloat) -> some View {
        WelcomeStageView(
            frame: screenshot,
            animates: !reduceMotion && scenePhase == .active,
            usesTopToolbar: usesTopToolbar
        )
        .frame(height: height)
        .id(step)
        .transition(stepTransition)
    }

    // MARK: - Step Definitions

    private var screenshot: WelcomeStageView.Frame {
        let device = usesTopToolbar ? "pad" : "phone"
        switch step {
        case 0:
            // Search & instant engine switch
            return .init(
                name: "guide-\(device)-home",
                top: 0.0,
                height: usesTopToolbar ? 0.56 : 1.0,
                start: CGPoint(x: usesTopToolbar ? 0.42 : 0.44, y: usesTopToolbar ? 0.068 : 0.935),
                effect: .searchFocus
            )
        case 1:
            // Large tab deck: horizontal browse + App Switcher upward fling-to-close
            return .init(
                name: "guide-\(device)-tabs",
                top: 0.0,
                height: usesTopToolbar ? 0.86 : 0.90,
                start: CGPoint(x: 0.50, y: 0.54),
                end: CGPoint(x: 0.50, y: 0.14),
                effect: .tabDeckClose
            )
        case 2:
            // Bookmarks & favorites: hold for floating menu, drag to reorder
            return .init(
                name: "guide-\(device)-home",
                top: usesTopToolbar ? 0.08 : 0.18,
                height: usesTopToolbar ? 0.64 : 0.58,
                start: CGPoint(x: usesTopToolbar ? 0.34 : 0.24, y: usesTopToolbar ? 0.38 : 0.42),
                end: CGPoint(x: usesTopToolbar ? 0.58 : 0.62, y: usesTopToolbar ? 0.38 : 0.42),
                effect: .bookmarkHoldMenu
            )
        case 3:
            // Menu -> Private mode crossfade + frosted status pill
            return .init(
                name: "guide-\(device)-menu",
                top: usesTopToolbar ? 0.04 : 0.06,
                height: usesTopToolbar ? 0.78 : 0.82,
                start: CGPoint(x: usesTopToolbar ? 0.40 : 0.31, y: usesTopToolbar ? 0.56 : 0.65),
                result: .init(name: "guide-phone-private", top: 0.04, height: 0.72),
                horizontalCrop: usesTopToolbar ? 0.18...0.82 : 0...1,
                effect: .privateModeToast
            )
        case 4:
            // Settings -> Appearance -> live theme swatch bloom
            return .init(
                name: "guide-\(device)-settings",
                top: usesTopToolbar ? 0.02 : 0.04,
                height: usesTopToolbar ? 0.78 : 0.82,
                start: CGPoint(x: usesTopToolbar ? 0.26 : 0.32, y: usesTopToolbar ? 0.46 : 0.54),
                effect: .appearanceSwatches
            )
        case 5:
            // Toolbar drag to collapse + full-bleed expansion
            return browserScreenshot(
                device: device,
                start: CGPoint(x: 0.50, y: toolbarY),
                end: CGPoint(x: 0.50, y: toolbarY + (usesTopToolbar ? -0.055 : 0.042)),
                effect: .toolbarCollapse
            )
        case 6:
            // Drag toolbar toward center -> "释放后返回主页" -> Home reveal
            return browserScreenshot(
                device: device,
                start: CGPoint(x: 0.50, y: toolbarY),
                end: CGPoint(x: 0.50, y: toolbarY + (usesTopToolbar ? 0.20 : -0.20)),
                result: .init(name: "guide-\(device)-home", top: 0.0, height: usesTopToolbar ? 0.56 : 0.66),
                effect: .returnHomeHint
            )
        default:
            // Global left-edge swipe back with live elastic glass bezel + surface depth
            return .init(
                name: "guide-\(device)-browser",
                top: usesTopToolbar ? 0.04 : 0.06,
                height: usesTopToolbar ? 0.72 : 0.78,
                start: CGPoint(x: 0.03, y: usesTopToolbar ? 0.46 : 0.58),
                end: CGPoint(x: usesTopToolbar ? 0.42 : 0.58, y: usesTopToolbar ? 0.46 : 0.58),
                result: .init(name: "guide-\(device)-home", top: 0.0, height: usesTopToolbar ? 0.72 : 0.78),
                effect: .edgeSwipeBack
            )
        }
    }

    private var toolbarY: CGFloat { usesTopToolbar ? 0.068 : 0.938 }

    private func browserScreenshot(
        device: String,
        start: CGPoint,
        end: CGPoint? = nil,
        result: WelcomeStageView.Page? = nil,
        effect: WelcomeStageView.AnimationEffect = .none
    ) -> WelcomeStageView.Frame {
        .init(
            name: "guide-\(device)-\(usesTopToolbar ? "home" : "browser")",
            top: usesTopToolbar ? 0.0 : 0.36,
            height: usesTopToolbar ? 0.56 : 0.64,
            start: start,
            end: end,
            result: result,
            effect: effect
        )
    }
}

// MARK: - Choreographed Studio Stage

private struct WelcomeStageView: View {
    enum AnimationEffect: Equatable {
        case none
        case searchFocus
        case tabDeckClose
        case bookmarkHoldMenu
        case privateModeToast
        case appearanceSwatches
        case toolbarCollapse
        case returnHomeHint
        case edgeSwipeBack
    }

    struct Page {
        let name: String
        let top: CGFloat
        let height: CGFloat
        var horizontalCrop: ClosedRange<CGFloat> = 0...1
    }

    struct Frame {
        let page: Page
        let start: CGPoint
        let end: CGPoint?
        let result: Page?
        let effect: AnimationEffect

        init(
            name: String, top: CGFloat, height: CGFloat, start: CGPoint,
            end: CGPoint? = nil, result: Page? = nil,
            horizontalCrop: ClosedRange<CGFloat> = 0...1,
            effect: AnimationEffect = .none
        ) {
            page = Page(name: name, top: top, height: height, horizontalCrop: horizontalCrop)
            self.start = start
            self.end = end
            self.result = result
            self.effect = effect
        }
    }

    let frame: Frame
    let animates: Bool
    let usesTopToolbar: Bool
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var started = Date.now

    /// Generous 3.1-second choreography cycle so each phase breathes naturally.
    private let cycleDuration: Double = 3.1

    var body: some View {
        Group {
            if animates {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    stage(phase: context.date.timeIntervalSince(started).truncatingRemainder(dividingBy: cycleDuration))
                }
            } else {
                stage(phase: nil)
            }
        }
        .onAppear { started = Date.now }
    }

    // MARK: - Stage Canvas

    @ViewBuilder
    private func stage(phase: Double?) -> some View {
        let t = phase ?? 1.45
        if let base = croppedImage(frame.page) {
            let aspect = base.size.width / max(base.size.height, 1)
            GeometryReader { geo in
                let maxWidth = max(120, geo.size.width - 14)
                let maxHeight = max(120, geo.size.height - 14)
                let fittedWidth = min(maxWidth, maxHeight * aspect)
                let fittedHeight = fittedWidth / max(aspect, 0.25)
                let size = CGSize(width: fittedWidth, height: fittedHeight)
                let outerRadius: CGFloat = usesTopToolbar ? 22 : 26
                let innerRadius: CGFloat = usesTopToolbar ? 17 : 21

                ZStack {
                    // Ambient halo behind the studio bezel
                    RoundedRectangle(cornerRadius: outerRadius + 8, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [
                                    stageGlowColor(t: t).opacity(colorScheme == .dark ? 0.30 : 0.20),
                                    stageGlowColor(t: t).opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 20,
                                endRadius: max(fittedWidth, fittedHeight) * 0.72
                            )
                        )
                        .frame(width: fittedWidth + 32, height: fittedHeight + 32)
                        .blur(radius: 18)

                    // Outer metallic/glass studio bezel
                    ZStack {
                        screenContent(base: base, t: t, size: size)
                            .frame(width: fittedWidth, height: fittedHeight)
                            .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                    }
                    .padding(5)
                    .background {
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: colorScheme == .dark
                                        ? [Color(white: 0.22), Color(white: 0.11)]
                                        : [Color.white.opacity(0.92), Color(white: 0.90).opacity(0.85)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.30 : 0.95),
                                        palette.cardStroke.opacity(0.55),
                                        Color.white.opacity(colorScheme == .dark ? 0.12 : 0.50)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    }
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.16),
                        radius: 26,
                        y: 14
                    )
                    .shadow(
                        color: stageGlowColor(t: t).opacity(colorScheme == .dark ? 0.22 : 0.10),
                        radius: 14,
                        y: 4
                    )
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func stageGlowColor(t: Double) -> Color {
        switch frame.effect {
        case .privateModeToast:
            return Color(red: 0.45, green: 0.36, blue: 0.92)
        case .appearanceSwatches:
            let swatches: [Color] = [
                palette.accent,
                Color(red: 0.16, green: 0.65, blue: 0.50),
                Color(red: 0.88, green: 0.54, blue: 0.16),
                Color(red: 0.50, green: 0.38, blue: 0.88)
            ]
            let idx = Int(max(0, (t - 0.85) / 0.52)) % swatches.count
            return t > 0.85 ? swatches[idx] : palette.accent
        default:
            return palette.accent
        }
    }

    // MARK: - Screen Layers & Effect Choreography

    @ViewBuilder
    private func screenContent(base: UIImage, t: Double, size: CGSize) -> some View {
        let edgeProgress = frame.effect == .edgeSwipeBack ? edgeSwipeAmount(t: t) : 0
        let edgeCompleting = frame.effect == .edgeSwipeBack && t >= 1.82 && t < 2.28
        let edgeArmed = frame.effect == .edgeSwipeBack && edgeProgress >= 0.58

        let crossfadeBlend: Double = {
            switch frame.effect {
            case .privateModeToast:
                return smoothWindow(t, fadeInStart: 1.05, fadeInEnd: 1.42, fadeOutStart: 2.68, fadeOutEnd: 3.0)
            case .returnHomeHint:
                return smoothWindow(t, fadeInStart: 1.72, fadeInEnd: 2.02, fadeOutStart: 2.75, fadeOutEnd: 3.05)
            default:
                return 0
            }
        }()

        ZStack {
            // Underlying surface revealed during global edge-swipe-back
            if frame.effect == .edgeSwipeBack, let destPage = frame.result, let destImg = croppedImage(destPage) {
                Image(uiImage: destImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(0.95 + 0.05 * edgeProgress)
                    .opacity(Double(0.45 + 0.55 * edgeProgress))
            }

            // Primary surface with subtle interactive motion
            Image(uiImage: base)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .modifier(
                    EdgeSwipeBackSurfaceModifier(
                        progress: edgeProgress,
                        isCompleting: edgeCompleting,
                        reduceMotion: !animates
                    )
                )
                .opacity(
                    frame.effect == .edgeSwipeBack && t >= 1.98 && t < 2.62
                        ? max(0, 1 - (t - 1.98) / 0.24)
                        : 1
                )

            // Crossfade destination (Private mode / Home)
            if crossfadeBlend > 0.005, let resultPage = frame.result, let resultImg = croppedImage(resultPage) {
                Image(uiImage: resultImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(0.985 + 0.015 * CGFloat(crossfadeBlend))
                    .opacity(crossfadeBlend)
            }

            // Step-specific live UI choreography
            effectOverlay(t: t, size: size, edgeProgress: edgeProgress, edgeArmed: edgeArmed, edgeCompleting: edgeCompleting)

            // Tactile Liquid Glass fingertip & motion trail
            fingertipOverlay(t: t, size: size)
        }
        .clipped()
    }

    @ViewBuilder
    private func effectOverlay(
        t: Double,
        size: CGSize,
        edgeProgress: CGFloat,
        edgeArmed: Bool,
        edgeCompleting: Bool
    ) -> some View {
        switch frame.effect {
        case .searchFocus:
            searchFocusOverlay(t: t, size: size)
        case .tabDeckClose:
            tabDeckCloseOverlay(t: t, size: size)
        case .bookmarkHoldMenu:
            bookmarkHoldMenuOverlay(t: t, size: size)
        case .privateModeToast:
            privateModeOverlay(t: t, size: size)
        case .appearanceSwatches:
            appearanceSwatchesOverlay(t: t, size: size)
        case .toolbarCollapse:
            toolbarCollapseOverlay(t: t, size: size)
        case .returnHomeHint:
            returnHomeOverlay(t: t, size: size)
        case .edgeSwipeBack:
            edgeSwipeBackOverlay(progress: edgeProgress, armed: edgeArmed, completing: edgeCompleting, size: size)
        case .none:
            EmptyView()
        }
    }

    // MARK: - 0. Search Focus & Engine Switcher

    private func searchFocusOverlay(t: Double, size: CGSize) -> some View {
        let reveal = CGFloat(smoothWindow(t, fadeInStart: 0.72, fadeInEnd: 1.02, fadeOutStart: 2.60, fadeOutEnd: 2.95))
        let activeEngineIndex = t < 1.55 ? 0 : (t < 2.15 ? 1 : 2)
        let engines: [(String, String, Color)] = [
            ("Google", "g.circle.fill", Color(red: 0.26, green: 0.52, blue: 0.96)),
            ("DuckDuckGo", "shield.lefthalf.filled", Color(red: 0.87, green: 0.36, blue: 0.20)),
            ("Bing", "magnifyingglass.circle.fill", Color(red: 0.05, green: 0.62, blue: 0.68))
        ]
        let typed = t < 1.25 ? "vela" : "vela.app"

        return VStack(spacing: 8) {
            // Live engine switcher glass capsule
            HStack(spacing: 6) {
                ForEach(Array(engines.enumerated()), id: \.offset) { idx, item in
                    let selected = idx == activeEngineIndex
                    HStack(spacing: 4) {
                        Image(systemName: item.1)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(selected ? .white : item.2)
                        if selected {
                            Text(item.0)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, selected ? 9 : 6)
                    .padding(.vertical, 5)
                    .background(selected ? item.2 : Color.primary.opacity(0.06), in: Capsule())
                }
            }
            .padding(5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.7) }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
            .offset(y: (1 - reveal) * 8)

            // Focused glowing omnibox pill
            HStack(spacing: 5) {
                Image(systemName: engines[activeEngineIndex].1)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(engines[activeEngineIndex].2)
                HStack(spacing: 1) {
                    Text(typed)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(palette.accent)
                        .frame(width: 1.6, height: 12)
                        .opacity(Int(t * 4) % 2 == 0 ? 1 : 0.25)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.accent)
            }
            .padding(.horizontal, 9)
            .frame(width: min(size.width * 0.90, 232), height: 34)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(palette.accent.opacity(0.75), lineWidth: 1.4)
            }
            .shadow(color: palette.accent.opacity(0.24), radius: 12, y: 3)
        }
        .scaleEffect(0.92 + 0.08 * reveal)
        .opacity(Double(reveal))
        .frame(width: size.width, height: size.height, alignment: usesTopToolbar ? .top : .bottom)
        .padding(.vertical, usesTopToolbar ? 14 : 18)
    }

    // MARK: - 1. Large Tab Deck: Horizontal Browse + App Switcher Swipe-Up Close

    private func tabDeckCloseOverlay(t: Double, size: CGSize) -> some View {
        // Phase A (0.35 -> 0.95): gentle horizontal card browse nudge
        // Phase B (1.05 -> 2.10): silky upward App Switcher fling-to-close on center card
        let liftProgress = easeOutQuint(clamp((t - 1.05) / 0.88))
        let resetFade = CGFloat(t > 2.55 ? (1 - clamp((t - 2.55) / 0.35)) : 1.0)
        let cardW = min(size.width * 0.62, 168)
        let cardH = min(size.height * 0.58, 210)
        let upwardOffset = -liftProgress * (cardH * 1.15)
        let cardScale = 1.0 - liftProgress * 0.14
        let cardOpacity = Double(max(0, 1.0 - max(0, (liftProgress - 0.38) / 0.56)) * resetFade)
        let incomingSlide = easeOutQuint(clamp((t - 1.48) / 0.55)) * resetFade

        return ZStack {
            // Subtle dim wash to spotlight the animated deck card
            Color.black.opacity(Double(0.14 * liftProgress * resetFade))

            // Next card gliding smoothly into center as the dismissed card clears
            miniTabDeckCard(
                title: String(localized: "少数派 · 效率指南", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                host: "read.vela.app",
                accent: Color(red: 0.92, green: 0.36, blue: 0.44),
                width: cardW,
                height: cardH
            )
            .scaleEffect(0.88 + 0.12 * incomingSlide)
            .offset(x: (1 - incomingSlide) * (cardW * 0.62))
            .opacity(Double(incomingSlide > 0.02 ? (0.35 + 0.65 * incomingSlide) : 0))

            // Active large card lifting smoothly upward (zero harsh red badge!)
            if liftProgress > 0.01 {
                miniTabDeckCard(
                    title: String(localized: "GitHub · 开源精选", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    host: "code.vela.app",
                    accent: palette.accent,
                    width: cardW,
                    height: cardH
                )
                .scaleEffect(cardScale)
                .offset(y: upwardOffset)
                .opacity(cardOpacity)
            }

            // Minimal frosted gesture cue pill at bottom
            if liftProgress > 0.05 && liftProgress < 0.72 {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                    Text("上滑关闭卡片")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.58), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6) }
                .frame(width: size.width, height: size.height, alignment: .bottom)
                .padding(.bottom, 16)
                .opacity(Double(min(1, liftProgress * 3.5)) * Double(1 - max(0, (liftProgress - 0.5) / 0.25)))
            }
        }
    }

    private func miniTabDeckCard(
        title: String,
        host: String,
        accent: Color,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(.ultraThinMaterial)

            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [accent.opacity(0.18), palette.surface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(accent.opacity(0.32))
                        .frame(width: width * 0.52, height: 10)
                    RoundedRectangle(cornerRadius: 10)
                        .fill(accent.opacity(0.20))
                        .frame(height: height * 0.34)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(palette.secondaryText.opacity(0.16))
                        .frame(width: width * 0.72, height: 7)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(palette.secondaryText.opacity(0.12))
                        .frame(width: width * 0.54, height: 7)
                    Spacer(minLength: 0)
                    Text(host)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.opacity(0.75))
                }
                .padding(11)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.24), radius: 18, y: 10)
    }

    // MARK: - 2. Bookmark Hold Floating Menu -> Smooth Reorder

    private func bookmarkHoldMenuOverlay(t: Double, size: CGSize) -> some View {
        let holdProgress = CGFloat(clamp((t - 0.30) / 0.48))
        let menuReveal = CGFloat(smoothWindow(t, fadeInStart: 0.72, fadeInEnd: 0.96, fadeOutStart: 1.56, fadeOutEnd: 1.78))
        let dragProgress = easeInOutCubic(clamp((t - 1.62) / 0.78))
        let resetFade = CGFloat(t > 2.65 ? (1 - clamp((t - 2.65) / 0.35)) : 1.0)

        let startPt = screenPoint(frame.start, in: size)
        let endPt = screenPoint(frame.end ?? frame.start, in: size)
        let tilePos = CGPoint(
            x: startPt.x + (endPt.x - startPt.x) * dragProgress,
            y: startPt.y + (endPt.y - startPt.y) * dragProgress
        )

        return ZStack(alignment: .topLeading) {
            // Destination drop slot halo when dragging
            if dragProgress > 0.05 {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.accent.opacity(Double(0.55 * dragProgress * resetFade)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    .frame(width: 44, height: 44)
                    .position(endPt)
            }

            // Lifted favorite tile with jelly elevation
            if holdProgress > 0.05 {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.accent, palette.accent.opacity(0.76)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                        .overlay {
                            Image(systemName: "star.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.5), lineWidth: 0.8)
                        }
                        .shadow(color: palette.accent.opacity(0.36), radius: 12, y: 6)
                }
                .scaleEffect(1.0 + 0.10 * min(1, holdProgress) + 0.04 * dragProgress)
                .opacity(Double(min(1, holdProgress * 2.4) * resetFade))
                .position(tilePos)
            }

            // Floating Liquid Glass quick-edit popover (auto-dismisses once drag starts)
            if menuReveal > 0.02 {
                VStack(alignment: .leading, spacing: 0) {
                    popoverRow(String(localized: "编辑收藏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "pencil", tint: palette.primaryText)
                    Divider().opacity(0.3)
                    popoverRow(String(localized: "置顶排序", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "arrow.up.to.line", tint: palette.primaryText)
                    Divider().opacity(0.3)
                    popoverRow(String(localized: "移除", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "trash", tint: .red)
                }
                .frame(width: 108)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.7)
                }
                .shadow(color: .black.opacity(0.20), radius: 14, y: 6)
                .scaleEffect(0.86 + 0.14 * menuReveal, anchor: .bottom)
                .opacity(Double(menuReveal))
                .position(
                    x: min(max(startPt.x + 18, 66), size.width - 66),
                    y: max(62, startPt.y - 68)
                )
            }
        }
    }

    private func popoverRow(_ title: String, _ symbol: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .frame(height: 27)
    }

    // MARK: - 3. Private Browsing Status Pill

    private func privateModeOverlay(t: Double, size: CGSize) -> some View {
        let reveal = CGFloat(smoothWindow(t, fadeInStart: 1.18, fadeInEnd: 1.50, fadeOutStart: 2.65, fadeOutEnd: 2.95))
        return HStack(spacing: 6) {
            Image(systemName: "eyeglasses")
                .font(.system(size: 12, weight: .bold))
            Text("无痕模式 · 隐私全隔离")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(
            LinearGradient(
                colors: [Color(red: 0.25, green: 0.22, blue: 0.42), Color(red: 0.14, green: 0.13, blue: 0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: Capsule()
        )
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7) }
        .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
        .offset(y: (1 - reveal) * -10)
        .opacity(Double(reveal))
        .frame(width: size.width, height: size.height, alignment: .top)
        .padding(.top, 16)
    }

    // MARK: - 4. Appearance Swatch Bloom

    private func appearanceSwatchesOverlay(t: Double, size: CGSize) -> some View {
        let reveal = CGFloat(smoothWindow(t, fadeInStart: 0.72, fadeInEnd: 1.05, fadeOutStart: 2.68, fadeOutEnd: 2.98))
        let swatches: [(String, Color)] = [
            (String(localized: "蔚蓝", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), palette.accent),
            (String(localized: "翡翠", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), Color(red: 0.16, green: 0.65, blue: 0.50)),
            (String(localized: "琥珀", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), Color(red: 0.88, green: 0.54, blue: 0.16)),
            (String(localized: "鸢尾", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), Color(red: 0.50, green: 0.38, blue: 0.88)),
            (String(localized: "绯红", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), Color(red: 0.86, green: 0.28, blue: 0.38))
        ]
        let activeIdx = t > 0.90 ? (Int((t - 0.90) / 0.44) % swatches.count) : 0
        let activeColor = swatches[activeIdx].1
        let compactDock = size.width < 220
        let dotSize: CGFloat = compactDock ? 19 : 24
        let dotSpacing: CGFloat = compactDock ? 8 : 11

        return ZStack(alignment: .bottom) {
            // Subtle ambient tint wash reflecting selected theme
            LinearGradient(
                colors: [activeColor.opacity(0.16 * Double(reveal)), .clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Floating Liquid Glass palette dock
            VStack(spacing: 6) {
                HStack(spacing: dotSpacing) {
                    ForEach(Array(swatches.enumerated()), id: \.offset) { idx, item in
                        let selected = idx == activeIdx
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [item.1, item.1.opacity(0.75)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: dotSize, height: dotSize)
                            .overlay {
                                if selected {
                                    Circle()
                                        .strokeBorder(.white, lineWidth: 2.0)
                                        .padding(1.5)
                                }
                            }
                            .scaleEffect(selected ? 1.18 : 0.92)
                            .shadow(color: item.1.opacity(selected ? 0.55 : 0.22), radius: selected ? 7 : 3)
                    }
                }
                Text("主题配色 · \(swatches[activeIdx].0)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.primaryText)
            }
            .padding(.horizontal, compactDock ? 12 : 16)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
            .offset(y: (1 - reveal) * 14)
            .opacity(Double(reveal))
            .padding(.bottom, 14)
        }
    }

    // MARK: - 5. Toolbar Collapse Gesture

    private func toolbarCollapseOverlay(t: Double, size: CGSize) -> some View {
        let hideProgress = easeInOutCubic(clamp((t - 0.85) / 0.72))
        let settleBack: CGFloat = t > 2.35 ? easeInOutCubic(clamp((t - 2.35) / 0.45)) : 0
        let collapsed = max(0, hideProgress - settleBack)

        return ZStack {
            // Subtle full-screen indicator pill when collapsed
            if collapsed > 0.35 {
                HStack(spacing: 5) {
                    Image(systemName: usesTopToolbar ? "arrow.down" : "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                    Text("已收起工具栏 · 向上滚动唤回")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.60), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6) }
                .opacity(Double((collapsed - 0.35) / 0.65))
                .frame(width: size.width, height: size.height, alignment: usesTopToolbar ? .top : .bottom)
                .padding(.vertical, 14)
            }

            // Frosted veil sweeping away the toolbar zone
            LinearGradient(
                colors: [
                    palette.surface.opacity(0.92 * Double(collapsed)),
                    palette.surface.opacity(0.0)
                ],
                startPoint: usesTopToolbar ? .top : .bottom,
                endPoint: usesTopToolbar ? .bottom : .top
            )
            .frame(height: size.height * 0.20)
            .frame(width: size.width, height: size.height, alignment: usesTopToolbar ? .top : .bottom)
        }
    }

    // MARK: - 6. Drag Toolbar to Return Home

    private func returnHomeOverlay(t: Double, size: CGSize) -> some View {
        let pull = easeOutQuint(clamp((t - 0.65) / 0.88))
        let armed = pull > 0.56
        let visible = t > 0.68 && t < 1.85
        let fadeOut = t > 1.62 ? (1 - clamp((t - 1.62) / 0.22)) : 1.0

        return Group {
            if visible {
                HStack(spacing: 6) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 11.5, weight: .bold))
                    Text(armed ? String(localized: "释放后返回主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "继续拖动返回主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(armed ? palette.onAccent : palette.primaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    if armed {
                        Capsule().fill(palette.accent)
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
                .overlay {
                    Capsule().strokeBorder(
                        armed ? Color.white.opacity(0.32) : Color.white.opacity(0.55),
                        lineWidth: 0.75
                    )
                }
                .shadow(
                    color: armed ? palette.accent.opacity(0.36) : Color.black.opacity(0.14),
                    radius: 12,
                    y: 4
                )
                .scaleEffect(armed ? 1.06 : 0.96)
                .offset(y: usesTopToolbar ? (16 + pull * 22) : (-16 - pull * 22))
                .opacity(Double(min(1, pull * 3.0)) * fadeOut)
                .frame(width: size.width, height: size.height, alignment: usesTopToolbar ? .top : .bottom)
            }
        }
    }

    // MARK: - 7. Global Elastic Edge-Swipe-Back (Live Shared Component!)

    private func edgeSwipeAmount(t: Double) -> CGFloat {
        // 0.45 -> 1.68: smooth elastic pull from left bezel
        // 1.68 -> 2.15: hold armed & release impulse
        // 2.65 -> 3.00: settle reset
        if t < 0.45 { return 0 }
        if t < 1.68 { return easeOutQuint(clamp((t - 0.45) / 1.10)) }
        if t < 2.28 { return 1.0 }
        return 0
    }

    private func edgeSwipeBackOverlay(
        progress: CGFloat,
        armed: Bool,
        completing: Bool,
        size: CGSize
    ) -> some View {
        let baseY = screenPoint(frame.start, in: size).y
        let anchorY = usesTopToolbar ? baseY : max(112, baseY - 40)
        return Group {
            if progress > 0.01 {
                EdgeSwipeBackIndicator(
                    intensity: progress,
                    armed: armed,
                    isCompleting: completing,
                    target: .webHistoryBack,
                    touchY: anchorY
                )
                .frame(width: size.width, height: size.height)
                .scaleEffect(usesTopToolbar ? 0.94 : 0.84, anchor: .leading)
            }
        }
    }

    // MARK: - Tactile Liquid Glass Fingertip & Trail

    private func fingertipOverlay(t: Double, size: CGSize) -> some View {
        let isDrag = frame.end != nil
        let dragStart: Double = {
            switch frame.effect {
            case .tabDeckClose: return 1.05
            case .bookmarkHoldMenu: return 1.62
            case .toolbarCollapse: return 0.80
            case .returnHomeHint: return 0.65
            case .edgeSwipeBack: return 0.45
            default: return 0.52
            }
        }()
        let dragDuration: Double = frame.effect == .edgeSwipeBack ? 1.15 : 0.88
        let dragT = isDrag ? easeInOutCubic(clamp((t - dragStart) / dragDuration)) : 0

        let origin = screenPoint(frame.start, in: size)
        let target = screenPoint(frame.end ?? frame.start, in: size)
        let current = CGPoint(
            x: origin.x + (target.x - origin.x) * dragT,
            y: origin.y + (target.y - origin.y) * dragT
        )

        let tapWave = (!isDrag && animates) ? clamp((t - 0.56) / 0.78) : 0
        let pressScale: CGFloat = (!isDrag && animates && t >= 0.42 && t <= 0.68) ? 0.82 : 1.0

        let fadeInEnd = frame.effect == .tabDeckClose ? 1.02 : 0.44
        let fadeOutStart: Double = {
            switch frame.effect {
            case .bookmarkHoldMenu: return 2.48
            case .tabDeckClose: return 2.02
            case .edgeSwipeBack: return 1.72
            case .returnHomeHint: return 1.60
            default: return 2.05
            }
        }()
        let fingerOpacity = animates
            ? min(clamp((t - max(0, fadeInEnd - 0.24)) / 0.24), clamp((fadeOutStart + 0.26 - t) / 0.26))
            : 0.92

        return ZStack(alignment: .topLeading) {
            if isDrag && dragT > 0.02 {
                // Smooth glowing gesture trail
                Path { path in
                    path.move(to: origin)
                    path.addLine(to: current)
                }
                .stroke(
                    LinearGradient(
                        colors: [palette.accent.opacity(0.06), palette.accent.opacity(0.75)],
                        startPoint: UnitPoint(x: origin.x / max(size.width, 1), y: origin.y / max(size.height, 1)),
                        endPoint: UnitPoint(x: current.x / max(size.width, 1), y: current.y / max(size.height, 1))
                    ),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .shadow(color: palette.accent.opacity(0.32), radius: 7)
            }

            if !isDrag && tapWave > 0.01 && tapWave < 0.99 {
                Circle()
                    .stroke(palette.accent.opacity((1 - tapWave) * 0.72), lineWidth: 2.2)
                    .frame(width: 24 + CGFloat(tapWave) * 38, height: 24 + CGFloat(tapWave) * 38)
                    .position(current)
            }

            // Frosted Liquid Glass fingertip orb
            ZStack {
                Circle()
                    .fill(palette.accent.opacity(0.22))
                    .frame(width: 30, height: 30)
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Circle().fill(palette.accent.opacity(0.38))
                    }
                    .overlay {
                        Circle().strokeBorder(.white, lineWidth: 2.2)
                    }
                    .frame(width: 20, height: 20)
            }
            .shadow(color: palette.accent.opacity(0.42), radius: 8, y: 2)
            .scaleEffect(pressScale)
            .position(current)
        }
        .opacity(fingerOpacity)
    }

    // MARK: - Geometry & Easing Helpers

    private func screenPoint(_ normalized: CGPoint, in size: CGSize) -> CGPoint {
        let left = frame.page.horizontalCrop.lowerBound
        let spanX = max(0.001, frame.page.horizontalCrop.upperBound - left)
        let spanY = max(0.001, frame.page.height)
        let nx = (normalized.x - left) / spanX
        let ny = (normalized.y - frame.page.top) / spanY
        return CGPoint(
            x: min(max(nx, 0.03), 0.97) * size.width,
            y: min(max(ny, 0.05), 0.95) * size.height
        )
    }

    private func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    private func easeInOutCubic(_ t: Double) -> CGFloat {
        let x = clamp(t)
        return CGFloat(x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2)
    }

    private func easeOutQuint(_ t: Double) -> CGFloat {
        let x = clamp(t)
        return CGFloat(1 - pow(1 - x, 5))
    }

    private func smoothWindow(
        _ t: Double,
        fadeInStart: Double,
        fadeInEnd: Double,
        fadeOutStart: Double,
        fadeOutEnd: Double
    ) -> Double {
        if t <= fadeInStart || t >= fadeOutEnd { return 0 }
        if t < fadeInEnd { return Double(easeOutQuint((t - fadeInStart) / max(0.001, fadeInEnd - fadeInStart))) }
        if t > fadeOutStart { return Double(1 - easeInOutCubic((t - fadeOutStart) / max(0.001, fadeOutEnd - fadeOutStart))) }
        return 1
    }

    private func croppedImage(_ page: Page) -> UIImage? {
        guard let image = UIImage(named: page.name), let cg = image.cgImage else { return nil }
        let fullW = CGFloat(cg.width)
        let fullH = CGFloat(cg.height)
        let crop = CGRect(
            x: fullW * page.horizontalCrop.lowerBound,
            y: fullH * page.top,
            width: fullW * (page.horizontalCrop.upperBound - page.horizontalCrop.lowerBound),
            height: fullH * page.height
        ).integral.intersection(CGRect(x: 0, y: 0, width: fullW, height: fullH))
        guard !crop.isEmpty, let sliced = cg.cropping(to: crop) else { return image }
        return UIImage(cgImage: sliced, scale: image.scale, orientation: image.imageOrientation)
    }
}
