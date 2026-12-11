//
//  BrowserWelcomeView.swift
//  Vela
//
//  Interactive onboarding tour showcasing crisp iPhone and iPad captures with
//  choreographed touch-ripple, swipe-trail, live gesture feedback, and
//  crossfade animations across all 8 steps.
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
        "从一次搜索开始",
        "让标签页井井有条",
        "把喜欢的网站留下",
        "按你的习惯浏览",
        "把 Vela 调成你的样子",
        "收起和唤回工具栏",
        "从工具栏返回主页",
        "从左边缘侧滑返回"
    ]

    private var descriptions: [String] { [
        "轻点地址栏，输入关键词或网址。点搜索引擎图标，可以切换本次搜索使用的引擎。",
        "横向滑动浏览标签页；直接向上拖动任意卡片即可动态关闭；长按弹出浮动编辑菜单，继续拖动可自由排序。",
        "在菜单里将网站存入书签或添加到主页；主页收藏与书签栏均支持长按即出编辑菜单，拖动时自动隐藏并换位排序。",
        "在菜单中使用无痕模式；在设置中管理网站权限、广告拦截、安全 DNS 与代理隔离。",
        "从菜单进入设置，选择主题、背景与工具栏。历史与书签建议、已打开标签页建议默认关闭，需要时可在搜索引擎设置中开启。",
        "在\(usesTopToolbar ? "顶部工具栏向上拖" : "底部工具栏向下拖")，松手收起工具栏。浏览网页时，向页面顶部滚动即可重新显示。",
        "在\(usesTopToolbar ? "顶部工具栏向下拖" : "底部工具栏向上拖")，看到返回主页的提示后松手，即可打开主页标签页。",
        "手指从屏幕左边缘向右滑，返回上一网页。在没有网页历史时，还可以返回来源标签页或主页。"
    ] }

    private var actionBadges: [(symbol: String, label: String)] { [
        ("magnifyingglass", "轻点地址栏"),
        ("arrow.up.circle", "上拖关闭 · 长按排序"),
        ("bookmark.fill", "长按编辑 · 拖动排序"),
        ("eyeglasses", "开启无痕"),
        ("paintpalette", "个性外观"),
        (usesTopToolbar ? "arrow.up" : "arrow.down", usesTopToolbar ? "向上轻拖" : "向下轻拖"),
        (usesTopToolbar ? "arrow.down" : "arrow.up", usesTopToolbar ? "向下轻拖" : "向上轻拖"),
        ("arrow.right", "左边缘右滑")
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

    private func regularLayout(viewportHeight: CGFloat) -> some View {
        let stageHeight = min(
            usesTopToolbar ? 440 : 350,
            max(240, viewportHeight * (usesTopToolbar ? 0.43 : 0.41))
        )
        return VStack(spacing: 0) {
            header

            ScrollView {
                VStack(spacing: 24) {
                    illustration(compact: false, height: stageHeight)
                        .frame(maxWidth: usesTopToolbar ? 560 : 356)
                        .padding(.top, 12)
                        .accessibilityHidden(true)

                    copy(compact: false)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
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
                illustration(compact: true, height: 220)
                    .frame(maxWidth: 320)
                    .accessibilityHidden(true)

                VStack(spacing: 12) {
                    Spacer(minLength: 0)
                    copy(compact: true)
                    Spacer(minLength: 8)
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
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("Vela · 使用指南")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
            Button("跳过", action: onFinish)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.secondaryText)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 24)
    }

    private func copy(compact: Bool) -> some View {
        let badge = actionBadges[step]
        return VStack(spacing: compact ? 8 : 12) {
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

            Text(titles[step])
                .font(compact ? .title3.bold() : .title.bold())
                .accessibilityAddTraits(.isHeader)

            Text(descriptions[step])
                .font(compact ? .footnote : .subheadline)
                .foregroundStyle(palette.secondaryText)
                .lineSpacing(compact ? 3 : 5)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: compact ? 400 : 440)
        .id(step)
        .transition(stepTransition)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            pager
            primaryButton(minHeight: 52)
            backButton
        }
        .frame(maxWidth: 360)
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
    }

    private var pager: some View {
        HStack(spacing: 8) {
            ForEach(0..<titles.count, id: \.self) { index in
                Button {
                    jumpToStep(index)
                } label: {
                    Capsule()
                        .fill(index == step ? palette.accent : palette.secondaryText.opacity(0.22))
                        .frame(width: index == step ? 26 : 7, height: 7)
                }
                .buttonStyle(.plain)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(step + 1) 步，共 \(titles.count) 步")
    }

    private func primaryButton(minHeight: CGFloat) -> some View {
        Button {
            if step == titles.count - 1 { onFinish() }
            else { changeStep(by: 1) }
        } label: {
            Text(step == titles.count - 1 ? "开始浏览" : "下一步")
                .font(.headline)
                .foregroundStyle(palette.onAccent)
                .frame(maxWidth: .infinity, minHeight: minHeight)
        }
        .buttonStyle(.borderedProminent)
        .clipShape(Capsule())
    }

    private var backButton: some View {
        Button("上一步") { changeStep(by: -1) }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 34)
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
                .combined(with: .scale(scale: 0.97)),
            removal: .move(edge: removalEdge)
                .combined(with: .opacity)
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
        WelcomeScreenshot(
            frame: screenshot,
            animates: !reduceMotion && scenePhase == .active,
            usesTopToolbar: usesTopToolbar
        )
        .frame(height: height)
        .id(step)
        .transition(stepTransition)
    }

    private var screenshot: WelcomeScreenshot.Frame {
        let device = usesTopToolbar ? "pad" : "phone"
        switch step {
        case 0:
            // Home + search bar with live omnibox focus feedback
            return .init(
                name: "guide-\(device)-home",
                top: usesTopToolbar ? 0 : 0.0,
                height: usesTopToolbar ? 0.46 : 1.0,
                start: CGPoint(x: usesTopToolbar ? 0.42 : 0.42, y: usesTopToolbar ? 0.068 : 0.946),
                effect: .searchFocus
            )
        case 1:
            // Tabs overview + direct upward drag-to-close demonstration
            return .init(
                name: "guide-\(device)-tabs",
                top: usesTopToolbar ? 0.01 : 0.03,
                height: usesTopToolbar ? 0.56 : 0.68,
                start: CGPoint(x: usesTopToolbar ? 0.36 : 0.30, y: usesTopToolbar ? 0.34 : 0.42),
                end: CGPoint(x: usesTopToolbar ? 0.36 : 0.30, y: usesTopToolbar ? 0.12 : 0.14),
                effect: .tabUpwardClose
            )
        case 2:
            // Bookmarks & home favorites: hold-to-show floating menu, drag to reorder
            return .init(
                name: "guide-\(device)-menu",
                top: usesTopToolbar ? 0.04 : 0.06,
                height: usesTopToolbar ? 0.72 : 0.78,
                start: CGPoint(x: usesTopToolbar ? 0.305 : 0.18, y: usesTopToolbar ? 0.195 : 0.252),
                end: CGPoint(x: usesTopToolbar ? 0.52 : 0.52, y: usesTopToolbar ? 0.195 : 0.252),
                horizontalCrop: usesTopToolbar ? 0.20...0.80 : 0...1,
                effect: .bookmarkHoldMenu
            )
        case 3:
            // Menu -> 无痕模式 -> Private Home crossfade + status pill
            return .init(
                name: "guide-\(device)-menu",
                top: usesTopToolbar ? 0.04 : 0.06,
                height: usesTopToolbar ? 0.72 : 0.78,
                start: CGPoint(x: usesTopToolbar ? 0.402 : 0.311, y: usesTopToolbar ? 0.578 : 0.668),
                result: .init(name: "guide-phone-private", top: 0.06, height: 0.52),
                horizontalCrop: usesTopToolbar ? 0.20...0.80 : 0...1,
                effect: .privateModeToast
            )
        case 4:
            // Settings -> 外观 row -> theme swatch bloom
            return .init(
                name: "guide-\(device)-settings",
                top: usesTopToolbar ? 0.02 : 0.04,
                height: usesTopToolbar ? 0.74 : 0.78,
                start: CGPoint(x: usesTopToolbar ? 0.20 : 0.28, y: usesTopToolbar ? 0.478 : 0.568),
                effect: .appearanceSwatches
            )
        case 5:
            // Drag toolbar to collapse with live toolbar hide animation
            return browserScreenshot(
                device: device,
                start: CGPoint(x: 0.50, y: toolbarY),
                end: CGPoint(x: 0.50, y: toolbarY + (usesTopToolbar ? -0.055 : 0.036)),
                effect: .toolbarCollapse
            )
        case 6:
            // Drag toolbar toward center with "松手返回主页" pill -> Home
            return browserScreenshot(
                device: device,
                start: CGPoint(x: 0.50, y: toolbarY),
                end: CGPoint(x: 0.50, y: toolbarY + (usesTopToolbar ? 0.22 : -0.22)),
                result: .init(name: "guide-\(device)-home", top: usesTopToolbar ? 0.0 : 0.04, height: usesTopToolbar ? 0.46 : 0.52),
                effect: .returnHomeHint
            )
        default:
            // Left-edge swipe back with live page slide + curved back chevron
            return .init(
                name: "guide-\(device)-browser",
                top: usesTopToolbar ? 0.05 : 0.08,
                height: usesTopToolbar ? 0.60 : 0.60,
                start: CGPoint(x: 0.028, y: 0.38),
                end: CGPoint(x: usesTopToolbar ? 0.48 : 0.56, y: 0.38),
                effect: .edgeSwipeBack
            )
        }
    }

    private var toolbarY: CGFloat { usesTopToolbar ? 0.068 : 0.948 }

    private func browserScreenshot(
        device: String,
        start: CGPoint,
        end: CGPoint? = nil,
        result: WelcomeScreenshot.Page? = nil,
        effect: WelcomeScreenshot.AnimationEffect = .none
    ) -> WelcomeScreenshot.Frame {
        .init(
            name: "guide-\(device)-\(usesTopToolbar ? "home" : "browser")",
            top: usesTopToolbar ? 0.0 : 0.44,
            height: usesTopToolbar ? 0.46 : 0.56,
            start: start,
            end: end,
            result: result,
            effect: effect
        )
    }
}

// MARK: - Animated Screenshot Showcase

private struct WelcomeScreenshot: View {
    enum AnimationEffect: Equatable {
        case none
        case searchFocus
        case tabUpwardClose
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
    @State private var started = Date()

    private static let cycleDuration: Double = 3.8
    private static let cardCornerRadius: CGFloat = 24

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animates)) { context in
            let phase = animates
                ? max(0, context.date.timeIntervalSince(started)).truncatingRemainder(dividingBy: Self.cycleDuration)
                : 1.25
            let rawBlend = min(1, max(0, min(phase - 1.65, 3.45 - phase) / 0.28))
            let blend = easeInOutCubic(rawBlend)

            GeometryReader { geometry in
                let available = geometry.size
                ZStack {
                    if let result = frame.result, blend > 0.001 {
                        picture(result, within: available, phase: nil, resultBlend: blend)
                            .scaleEffect(0.985 + 0.015 * blend)
                            .opacity(blend)
                    }
                    picture(frame.page, within: available, phase: phase, resultBlend: blend)
                        .scaleEffect(frame.result == nil ? 1 : 1 - 0.015 * blend)
                        .opacity(frame.result == nil ? 1 : 1 - blend)
                }
                .frame(width: available.width, height: available.height)
            }
        }
        .onAppear { started = Date() }
        .onChange(of: animates) { _, active in if active { started = Date() } }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func picture(_ page: Page, within available: CGSize, phase: Double?, resultBlend: Double) -> some View {
        if let screenshot = UIImage(named: page.name) {
            let ratio = screenshot.size.width / screenshot.size.height
            let visibleWidth = page.horizontalCrop.upperBound - page.horizontalCrop.lowerBound
            let fullHeight = min(available.width / (ratio * visibleWidth), available.height / page.height)
            let width = fullHeight * ratio
            let displayWidth = visibleWidth * width
            let displayHeight = page.height * fullHeight
            let dragProgress = phase.map { gestureProgress(for: $0) } ?? 0

            ZStack(alignment: .topLeading) {
                // Underlying previous-page backdrop revealed during left-edge swipe back
                if frame.effect == .edgeSwipeBack, phase != nil {
                    palette.surface
                        .overlay(alignment: .leading) {
                            LinearGradient(
                                colors: [palette.accent.opacity(0.14), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        }
                }

                Image(uiImage: screenshot)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: width, height: fullHeight)
                    .offset(x: -page.horizontalCrop.lowerBound * width, y: -page.top * fullHeight)
                    .frame(width: displayWidth, height: displayHeight, alignment: .topLeading)
                    .offset(
                        x: (frame.effect == .edgeSwipeBack && phase != nil)
                            ? dragProgress * displayWidth * 0.24
                            : 0
                    )
                    .shadow(
                        color: Color.black.opacity(frame.effect == .edgeSwipeBack && dragProgress > 0.02 ? 0.22 : 0),
                        radius: 12,
                        x: -4
                    )

                // Step-specific live interactive response layer
                if let phase {
                    effectOverlay(
                        phase: phase,
                        dragProgress: dragProgress,
                        displaySize: CGSize(width: displayWidth, height: displayHeight)
                    )
                    gestureIndicator(phase: phase, width: width, height: fullHeight)
                } else if frame.effect == .privateModeToast, resultBlend > 0.2 {
                    privateModeToastOverlay(blend: resultBlend, displaySize: CGSize(width: displayWidth, height: displayHeight))
                }
            }
            .frame(width: displayWidth, height: displayHeight, alignment: .topLeading)
            .clipShape(.rect(cornerRadius: Self.cardCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.24 : 0.85),
                                palette.secondaryText.opacity(colorScheme == .dark ? 0.22 : 0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.25
                    )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.14),
                radius: 22,
                y: 11
            )
        }
    }

    // MARK: - Live Step Effects

    @ViewBuilder
    private func effectOverlay(
        phase: Double,
        dragProgress: CGFloat,
        displaySize: CGSize
    ) -> some View {
        let postTap: CGFloat = CGFloat(animates ? easeInOutCubic(min(1, max(0, min((phase - 0.78) / 0.30, (3.35 - phase) / 0.30)))) : 1.0)

        switch frame.effect {
        case .searchFocus:
            if postTap > 0.01 {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.accent)
                        Text("vela.browser")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Text("切换引擎")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: usesTopToolbar ? .top : .bottom)
                .padding(usesTopToolbar ? .top : .bottom, 14)
                .scaleEffect(0.92 + 0.08 * postTap)
                .opacity(Double(postTap))
            }

        case .tabUpwardClose:
            // Demonstrates direct upward drag-to-close on a live floating tab card
            let cardLift = dragProgress * displaySize.height * 0.42
            let flyOut: CGFloat = CGFloat(animates ? easeInOutCubic(min(1, max(0, (phase - 1.50) / 0.35))) : 0)
            let resetFade: CGFloat = CGFloat(animates ? min(1, max(0, (3.65 - phase) / 0.20)) : 1)
            let cardOpacity = Double((1 - flyOut) * resetFade)
            let armed = dragProgress > 0.42

            if cardOpacity > 0.01 {
                VStack(spacing: 6) {
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay {
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(palette.accent.opacity(0.22))
                                        .frame(height: 12)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(palette.secondaryText.opacity(0.16))
                                        .frame(height: 8)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(palette.secondaryText.opacity(0.12))
                                        .frame(height: 8)
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(armed ? Color.red.opacity(0.8) : palette.accent.opacity(0.6), lineWidth: 1.5)
                            }

                        if armed {
                            Label("松手关闭", systemImage: "arrow.up.circle.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.red.opacity(0.92), in: Capsule())
                                .padding(.top, 8)
                        }
                    }
                    .frame(width: displaySize.width * 0.38, height: displaySize.height * 0.42)
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
                }
                .position(
                    x: displaySize.width * 0.34,
                    y: displaySize.height * 0.56 - cardLift - flyOut * 90
                )
                .scaleEffect(1 - 0.14 * dragProgress - 0.12 * flyOut)
                .opacity(cardOpacity)
            }

        case .bookmarkHoldMenu:
            // Shows floating glass edit menu immediately on hold (0.35..1.05s),
            // then hides menu as soon as drag-to-reorder starts (>1.05s)
            let menuVisible: CGFloat = CGFloat(animates
                ? easeInOutCubic(min(1, max(0, min((phase - 0.35) / 0.18, (1.12 - phase) / 0.16))))
                : 1.0)
            let dragSlide: CGFloat = CGFloat(animates
                ? easeInOutCubic(min(1, max(0, (phase - 1.10) / 0.75)))
                : 0.0)
            let resetAlpha: Double = animates ? min(1, max(0, (3.45 - phase) / 0.25)) : 1.0

            ZStack(alignment: .topLeading) {
                if menuVisible > 0.01 {
                    VStack(alignment: .leading, spacing: 0) {
                        menuRow("编辑", "pencil", tint: palette.primaryText)
                        Divider().opacity(0.4)
                        menuRow("新标签页打开", "plus.square.on.square", tint: palette.primaryText)
                        Divider().opacity(0.4)
                        menuRow("删除", "trash", tint: .red)
                    }
                    .frame(width: 132)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(palette.cardStroke, lineWidth: 0.6)
                    }
                    .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    .scaleEffect(0.88 + 0.12 * menuVisible)
                    .opacity(Double(menuVisible))
                    .position(x: displaySize.width * 0.48, y: displaySize.height * 0.52)
                }

                if dragSlide > 0.01 && resetAlpha > 0.01 {
                    HStack(spacing: 6) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text("拖动换位排序")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(palette.accent.opacity(0.6), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                    .position(
                        x: displaySize.width * (0.30 + 0.34 * dragSlide),
                        y: displaySize.height * 0.32
                    )
                    .opacity(resetAlpha)
                }
            }

        case .appearanceSwatches:
            if postTap > 0.01 {
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { idx in
                        let colors: [Color] = [.blue, .indigo, .teal, .orange]
                        Circle()
                            .fill(colors[idx])
                            .frame(width: 18, height: 18)
                            .overlay {
                                if idx == 0 {
                                    Circle().strokeBorder(.white, lineWidth: 2)
                                }
                            }
                    }
                    Text("主题与玻璃质感")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(palette.cardStroke, lineWidth: 0.6) }
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                .scaleEffect(0.9 + 0.1 * postTap)
                .opacity(Double(postTap))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 18)
            }

        case .toolbarCollapse:
            let collapsed = animates
                ? easeInOutCubic(min(1, max(0, min((phase - 0.85) / 0.35, (3.30 - phase) / 0.30))))
                : 0.85
            if collapsed > 0.01 {
                Label("工具栏已收起", systemImage: usesTopToolbar ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(palette.cardStroke, lineWidth: 0.6) }
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                    .opacity(collapsed)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: usesTopToolbar ? .top : .bottom)
                    .padding(usesTopToolbar ? .top : .bottom, 16)
            }

        case .returnHomeHint:
            let hintAlpha: CGFloat = CGFloat(animates
                ? min(1, max(0, min((phase - 0.72) / 0.22, (1.68 - phase) / 0.20)))
                : 0.9)
            if hintAlpha > 0.01 {
                Label("松手返回主页", systemImage: "house.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.accent, in: Capsule())
                    .shadow(color: palette.accent.opacity(0.35), radius: 10, y: 4)
                    .scaleEffect(0.9 + 0.1 * hintAlpha)
                    .opacity(Double(hintAlpha))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }

        case .edgeSwipeBack:
            if dragProgress > 0.03 {
                let committed = dragProgress > 0.55
                ZStack {
                    Capsule()
                        .fill(committed ? palette.accent : Color.primary.opacity(0.18))
                        .frame(width: 28 + dragProgress * 12, height: 48)
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(committed ? .white : palette.primaryText)
                }
                .shadow(color: (committed ? palette.accent : Color.black).opacity(0.28), radius: 8, x: 2)
                .position(x: 10 + dragProgress * 18, y: displaySize.height * 0.50)
                .opacity(min(1, Double(dragProgress) * 2.4))
            }

        case .none, .privateModeToast:
            EmptyView()
        }
    }

    private func privateModeToastOverlay(blend: Double, displaySize: CGSize) -> some View {
        Label("无痕模式已开启", systemImage: "eyeglasses")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.68), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6) }
            .opacity(blend)
            .frame(width: displaySize.width, height: displaySize.height, alignment: .top)
            .padding(.top, 14)
    }

    private func menuRow(_ title: String, _ symbol: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .frame(width: 14)
            Text(title)
                .font(.caption2.weight(.medium))
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .frame(height: 28)
    }

    // MARK: - Fingertip & Swipe Trail Indicator

    private func gestureProgress(for phase: Double) -> CGFloat {
        let startDelay = frame.effect == .bookmarkHoldMenu ? 1.10 : 0.48
        let raw = animates ? min(1, max(0, (phase - startDelay) / 0.92)) : 1
        return CGFloat(easeInOutCubic(raw))
    }

    private func gestureIndicator(phase: Double, width: CGFloat, height: CGFloat) -> some View {
        let eased = gestureProgress(for: phase)
        let left = frame.page.horizontalCrop.lowerBound
        let origin = CGPoint(x: (frame.start.x - left) * width, y: (frame.start.y - frame.page.top) * height)
        let target = frame.end ?? frame.start
        let end = CGPoint(x: (target.x - left) * width, y: (target.y - frame.page.top) * height)
        let touch = CGPoint(
            x: origin.x + (end.x - origin.x) * eased,
            y: origin.y + (end.y - origin.y) * eased
        )

        let isDrag = frame.end != nil
        let tapWave = animates ? min(1, max(0, (phase - 0.62) / 0.88)) : 0.45
        let pressScale: CGFloat = (!isDrag && animates && phase >= 0.45 && phase <= 0.72) ? 0.84 : 1.0
        let indicatorOpacity: Double = animates
            ? min(1, max(0, min((phase - 0.22) / 0.22, (2.05 - phase) / 0.25)))
            : 1.0

        return ZStack(alignment: .topLeading) {
            if isDrag, eased > 0.02 {
                Path { path in
                    path.move(to: origin)
                    path.addLine(to: touch)
                }
                .stroke(
                    LinearGradient(
                        colors: [palette.accent.opacity(0.15), palette.accent.opacity(0.85)],
                        startPoint: UnitPoint(x: origin.x / max(width, 1), y: origin.y / max(height, 1)),
                        endPoint: UnitPoint(x: touch.x / max(width, 1), y: touch.y / max(height, 1))
                    ),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                )
                .shadow(color: palette.accent.opacity(0.35), radius: 6)

                Circle()
                    .fill(palette.accent.opacity(0.35))
                    .frame(width: 9, height: 9)
                    .position(origin)
            }

            if !isDrag, tapWave > 0, tapWave < 1 {
                Circle()
                    .stroke(palette.accent.opacity((1 - tapWave) * 0.65), lineWidth: 2.5)
                    .frame(width: 24 + CGFloat(tapWave) * 34, height: 24 + CGFloat(tapWave) * 34)
                    .position(touch)
            }

            ZStack {
                Circle()
                    .fill(palette.accent.opacity(0.24))
                    .frame(width: 28, height: 28)
                Circle()
                    .fill(palette.accent.opacity(0.45))
                    .overlay {
                        Circle().strokeBorder(.white, lineWidth: 2.2)
                    }
                    .overlay {
                        Circle().strokeBorder(palette.accent.opacity(0.85), lineWidth: 1).padding(-1.5)
                    }
                    .frame(width: 19, height: 19)
            }
            .shadow(color: palette.accent.opacity(0.4), radius: 8, y: 2)
            .scaleEffect(pressScale)
            .position(touch)
        }
        .opacity(isDrag || frame.result != nil ? indicatorOpacity : max(0.35, indicatorOpacity))
    }

    private func easeInOutCubic(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
