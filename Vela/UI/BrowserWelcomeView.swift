//
//  BrowserWelcomeView.swift
//  Vela
//
//  Interactive onboarding tour showcasing crisp iPhone and iPad captures with
//  choreographed touch-ripple, swipe-trail and crossfade animations.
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
        "点工具栏的标签页按钮查看、切换或关闭页面，也可以新建一个标签页继续探索。",
        "在菜单里选择添加书签或收藏，把网站存进书签，或添加到主页，方便下次打开。",
        "在菜单中使用无痕模式；在设置中管理网站权限、广告拦截和用户脚本。",
        "从菜单进入设置，选择主题、背景与工具栏。历史与书签建议、已打开标签页建议默认关闭，需要时可在搜索引擎设置中开启。",
        "在\(usesTopToolbar ? "顶部工具栏向上拖" : "底部工具栏向下拖")，松手收起工具栏。浏览网页时，向页面顶部滚动即可重新显示。",
        "在\(usesTopToolbar ? "顶部工具栏向下拖" : "底部工具栏向上拖")，看到返回首页的提示后松手，即可打开主页标签页。",
        "手指从屏幕左边缘向右滑，返回上一网页。在没有网页历史时，还可以返回来源标签页或主页。"
    ] }

    private var actionBadges: [(symbol: String, label: String)] { [
        ("magnifyingglass", "轻点地址栏"),
        ("plus", "新建标签页"),
        ("bookmark", "添加书签"),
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
            // A phone in landscape has far less height than the vertical tour
            // needs; switch to a two-column tour instead of letting the
            // scrollable column disappear behind the pager.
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
            animates: !reduceMotion && scenePhase == .active
        )
        .frame(height: height)
        .id(step)
        .transition(stepTransition)
    }

    private var screenshot: WelcomeScreenshot.Frame {
        let device = usesTopToolbar ? "pad" : "phone"
        switch step {
        case 0:
            // Home + search bar with brand engine icon
            return .init(
                name: "guide-\(device)-home",
                top: usesTopToolbar ? 0 : 0.0,
                height: usesTopToolbar ? 0.46 : 1.0,
                start: CGPoint(x: usesTopToolbar ? 0.42 : 0.42, y: usesTopToolbar ? 0.068 : 0.946)
            )
        case 1:
            // Tabs overview + create tab button
            return .init(
                name: "guide-\(device)-tabs",
                top: usesTopToolbar ? 0.01 : 0.03,
                height: usesTopToolbar ? 0.56 : 0.68,
                start: CGPoint(x: usesTopToolbar ? 0.818 : 0.618, y: usesTopToolbar ? 0.072 : 0.114)
            )
        case 2:
            // Clean unified menu panel -> 添加书签 tile
            return .init(
                name: "guide-\(device)-menu",
                top: usesTopToolbar ? 0.04 : 0.06,
                height: usesTopToolbar ? 0.72 : 0.78,
                start: CGPoint(x: usesTopToolbar ? 0.305 : 0.123, y: usesTopToolbar ? 0.195 : 0.252),
                horizontalCrop: usesTopToolbar ? 0.20...0.80 : 0...1
            )
        case 3:
            // Clean unified menu panel -> 无痕模式 tile -> dark Private Home
            return .init(
                name: "guide-\(device)-menu",
                top: usesTopToolbar ? 0.04 : 0.06,
                height: usesTopToolbar ? 0.72 : 0.78,
                start: CGPoint(x: usesTopToolbar ? 0.402 : 0.311, y: usesTopToolbar ? 0.578 : 0.668),
                result: .init(name: "guide-phone-private", top: 0.06, height: 0.52),
                horizontalCrop: usesTopToolbar ? 0.20...0.80 : 0...1
            )
        case 4:
            // Upgraded Settings with User Avatar + vibrant icons -> 外观 row
            return .init(
                name: "guide-\(device)-settings",
                top: usesTopToolbar ? 0.02 : 0.04,
                height: usesTopToolbar ? 0.74 : 0.78,
                start: CGPoint(x: usesTopToolbar ? 0.20 : 0.28, y: usesTopToolbar ? 0.478 : 0.568)
            )
        case 5:
            // Drag toolbar to collapse
            return browserScreenshot(
                device: device,
                start: CGPoint(x: 0.50, y: toolbarY),
                end: CGPoint(x: 0.50, y: toolbarY + (usesTopToolbar ? -0.055 : 0.036))
            )
        case 6:
            // Drag toolbar toward center to return Home
            return browserScreenshot(
                device: device,
                start: CGPoint(x: 0.50, y: toolbarY),
                end: CGPoint(x: 0.50, y: toolbarY + (usesTopToolbar ? 0.22 : -0.22)),
                result: .init(name: "guide-\(device)-home", top: usesTopToolbar ? 0.0 : 0.04, height: usesTopToolbar ? 0.46 : 0.52)
            )
        default:
            // Left-edge swipe back on editorial webpage
            return .init(
                name: "guide-\(device)-browser",
                top: usesTopToolbar ? 0.05 : 0.08,
                height: usesTopToolbar ? 0.60 : 0.60,
                start: CGPoint(x: 0.028, y: 0.38),
                end: CGPoint(x: usesTopToolbar ? 0.48 : 0.56, y: 0.38)
            )
        }
    }

    private var toolbarY: CGFloat { usesTopToolbar ? 0.068 : 0.948 }

    private func browserScreenshot(
        device: String,
        start: CGPoint,
        end: CGPoint? = nil,
        result: WelcomeScreenshot.Page? = nil
    ) -> WelcomeScreenshot.Frame {
        .init(
            name: "guide-\(device)-\(usesTopToolbar ? "home" : "browser")",
            top: usesTopToolbar ? 0.0 : 0.44,
            height: usesTopToolbar ? 0.46 : 0.56,
            start: start,
            end: end,
            result: result
        )
    }
}

// MARK: - Animated Screenshot Showcase

private struct WelcomeScreenshot: View {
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

        init(
            name: String, top: CGFloat, height: CGFloat, start: CGPoint,
            end: CGPoint? = nil, result: Page? = nil, horizontalCrop: ClosedRange<CGFloat> = 0...1
        ) {
            page = Page(name: name, top: top, height: height, horizontalCrop: horizontalCrop)
            self.start = start
            self.end = end
            self.result = result
        }
    }

    let frame: Frame
    let animates: Bool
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
                        picture(result, within: available, phase: nil)
                            .scaleEffect(0.985 + 0.015 * blend)
                            .opacity(blend)
                    }
                    picture(frame.page, within: available, phase: phase)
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
    private func picture(_ page: Page, within available: CGSize, phase: Double?) -> some View {
        if let screenshot = UIImage(named: page.name) {
            let ratio = screenshot.size.width / screenshot.size.height
            let visibleWidth = page.horizontalCrop.upperBound - page.horizontalCrop.lowerBound
            let fullHeight = min(available.width / (ratio * visibleWidth), available.height / page.height)
            let width = fullHeight * ratio
            let displayWidth = visibleWidth * width
            let displayHeight = page.height * fullHeight

            Image(uiImage: screenshot)
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: fullHeight)
                .offset(x: -page.horizontalCrop.lowerBound * width, y: -page.top * fullHeight)
                .frame(width: displayWidth, height: displayHeight, alignment: .topLeading)
                .overlay(alignment: .topLeading) {
                    if let phase {
                        gestureIndicator(phase: phase, width: width, height: fullHeight)
                    }
                }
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

    private func gestureIndicator(phase: Double, width: CGFloat, height: CGFloat) -> some View {
        let rawProgress = animates ? min(1, max(0, (phase - 0.48) / 0.92)) : 1
        let eased = CGFloat(easeInOutCubic(rawProgress))
        let left = frame.page.horizontalCrop.lowerBound
        let origin = CGPoint(x: (frame.start.x - left) * width, y: (frame.start.y - frame.page.top) * height)
        let target = frame.end ?? frame.start
        let end = CGPoint(x: (target.x - left) * width, y: (target.y - frame.page.top) * height)
        let touch = CGPoint(
            x: origin.x + (end.x - origin.x) * eased,
            y: origin.y + (end.y - origin.y) * eased
        )

        // Tap ripple wave expands after press contact on tap-only steps.
        let isDrag = frame.end != nil
        let tapWave = animates ? min(1, max(0, (phase - 0.62) / 0.88)) : 0.45
        let pressScale: CGFloat = (!isDrag && animates && phase >= 0.45 && phase <= 0.72) ? 0.84 : 1.0
        let indicatorOpacity: Double = animates
            ? min(1, max(0, min((phase - 0.22) / 0.22, (1.72 - phase) / 0.25)))
            : 1.0

        return ZStack(alignment: .topLeading) {
            // Glowing gradient swipe path for drag/swipe steps.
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

                // Origin anchor dot
                Circle()
                    .fill(palette.accent.opacity(0.35))
                    .frame(width: 9, height: 9)
                    .position(origin)
            }

            // Expanding ripple halo
            if !isDrag, tapWave > 0, tapWave < 1 {
                Circle()
                    .stroke(palette.accent.opacity((1 - tapWave) * 0.65), lineWidth: 2.5)
                    .frame(width: 24 + CGFloat(tapWave) * 34, height: 24 + CGFloat(tapWave) * 34)
                    .position(touch)
            }

            // Crisp translucent fingertip puck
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
