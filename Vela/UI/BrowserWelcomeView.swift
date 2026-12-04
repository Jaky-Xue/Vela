// The guide shows simulator screenshots with animated touch indicators.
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
    private let layout: InterfaceLayoutMode

    init(initialStep: Int = 0, layout: InterfaceLayoutMode = .automatic, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        self.layout = layout
        _step = State(initialValue: min(Self.stepCount - 1, max(0, initialStep)))
    }

    private let titles = ["从一次搜索开始", "让标签页井井有条", "把喜欢的网站留下", "按你的习惯浏览", "把 Vela 调成你的样子", "收起和唤回工具栏", "从工具栏返回主页", "从左边缘侧滑返回"]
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
                    regularLayout
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { AmbientBackgroundView() }
        .foregroundStyle(palette.primaryText)
        .tint(palette.accent)
    }

    private var regularLayout: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(spacing: 28) {
                    illustration(compact: false)
                        .frame(maxWidth: 340)
                        .padding(.top, 28)
                        .accessibilityHidden(true)

                    copy(compact: false)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactLayout: some View {
        VStack(spacing: 0) {
            header

            HStack(alignment: .center, spacing: 24) {
                ScrollView {
                    illustration(compact: true)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                }
                .scrollIndicators(.hidden)
                .frame(maxWidth: 300)

                VStack(spacing: 12) {
                    Spacer(minLength: 0)
                    copy(compact: true)
                    Spacer(minLength: 8)
                    pager
                    primaryButton(minHeight: 46)
                    backButton
                }
                .frame(maxWidth: 400)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack {
            Text("Vela · 使用指南")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.secondaryText)
            Spacer()
            Button("跳过", action: onFinish)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 24)
    }

    private func copy(compact: Bool) -> some View {
        VStack(spacing: compact ? 10 : 14) {
            Text(titles[step])
                .font(compact ? .title2.bold() : .largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(descriptions[step])
                .font(compact ? .footnote : .body)
                .foregroundStyle(palette.secondaryText)
                .lineSpacing(compact ? 3 : 5)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: compact ? 400 : 440)
        .id(step)
        .transition(.opacity)
    }

    private var footer: some View {
        VStack(spacing: 18) {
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
                Capsule()
                    .fill(index == step ? palette.accent : palette.secondaryText.opacity(0.2))
                    .frame(width: index == step ? 24 : 6, height: 6)
            }
        }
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
                .frame(maxWidth: .infinity, minHeight: minHeight)
        }
        .buttonStyle(.borderedProminent)
        .clipShape(Capsule())
    }

    private var backButton: some View {
        Button("上一步") { changeStep(by: -1) }
            .frame(minHeight: 36)
            .disabled(step == 0)
            .opacity(step == 0 ? 0 : 1)
            .accessibilityHidden(step == 0)
    }

    private func changeStep(by delta: Int) {
        withAnimation(BrowserMotion.backdrop(reduceMotion)) {
            step = min(titles.count - 1, max(0, step + delta))
        }
    }

    private func illustration(compact: Bool) -> some View {
        WelcomeScreenshot(
            frame: screenshot,
            animates: !reduceMotion && scenePhase == .active
        )
        .frame(height: compact ? 160 : 240)
        .id(step)
        .transition(.opacity)
    }

    private var screenshot: WelcomeScreenshot.Frame {
        let device = usesTopToolbar ? "pad" : "phone"
        switch step {
        case 0:
            return .init(name: "guide-\(device)-home", top: usesTopToolbar ? 0 : 0.70,
                         height: usesTopToolbar ? 0.32 : 0.30,
                         start: CGPoint(x: 0.48, y: toolbarY))
        case 1:
            return .init(name: "guide-\(device)-tabs", top: 0.04, height: 0.56,
                         start: CGPoint(x: usesTopToolbar ? 0.80 : 0.60, y: usesTopToolbar ? 0.085 : 0.123))
        case 2:
            return .init(name: "guide-\(device)-menu", top: 0.06, height: 0.70,
                         start: CGPoint(x: usesTopToolbar ? 0.285 : 0.124, y: usesTopToolbar ? 0.196 : 0.218),
                         horizontalCrop: usesTopToolbar ? 0.23...0.77 : 0...1)
        case 3:
            return .init(name: "guide-\(device)-menu", top: 0.06, height: 0.70,
                         start: CGPoint(x: usesTopToolbar ? 0.392 : 0.314, y: usesTopToolbar ? 0.62 : 0.64),
                         result: .init(name: "guide-phone-private", top: 0.07, height: 0.45),
                         horizontalCrop: usesTopToolbar ? 0.23...0.77 : 0...1)
        case 4:
            return .init(name: "guide-\(device)-settings", top: 0.08, height: 0.53,
                         start: CGPoint(x: 0.26, y: 0.34))
        case 5:
            return browserScreenshot(device: device, start: CGPoint(x: 0.55, y: toolbarY),
                                     end: CGPoint(x: 0.55, y: toolbarY + (usesTopToolbar ? -0.07 : 0.027)))
        case 6:
            return browserScreenshot(device: device, start: CGPoint(x: 0.55, y: toolbarY),
                                     end: CGPoint(x: 0.55, y: toolbarY + (usesTopToolbar ? 0.22 : -0.22)),
                                     result: .init(name: "guide-\(device)-home", top: 0.03, height: 0.40))
        default:
            return .init(name: "guide-\(device)-browser", top: 0.04, height: 0.52,
                         start: CGPoint(x: 0.025, y: 0.43), end: CGPoint(x: 0.50, y: 0.43))
        }
    }

    private var toolbarY: CGFloat { usesTopToolbar ? 0.09 : 0.96 }

    private func browserScreenshot(
        device: String,
        start: CGPoint,
        end: CGPoint? = nil,
        result: WelcomeScreenshot.Page? = nil
    ) -> WelcomeScreenshot.Frame {
        .init(name: "guide-\(device)-\(usesTopToolbar ? "home" : "browser")",
              top: usesTopToolbar ? 0 : 0.58, height: 0.42,
              start: start, end: end, result: result)
    }
}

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
    @State private var started = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { context in
            let phase = animates ? max(0, context.date.timeIntervalSince(started))
                .truncatingRemainder(dividingBy: 3.6) : 1
            let blend = min(1, max(0, min(phase - 1.55, 3.35 - phase) / 0.2))
            GeometryReader { geometry in
                let available = geometry.size
                ZStack {
                    if let result = frame.result, blend > 0 {
                        picture(result, within: available, phase: nil)
                            .opacity(blend)
                    }
                    picture(frame.page, within: available, phase: phase)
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
            Image(uiImage: screenshot)
                .resizable()
                .frame(width: width, height: fullHeight)
                .offset(x: -page.horizontalCrop.lowerBound * width, y: -page.top * fullHeight)
                .frame(width: visibleWidth * width, height: page.height * fullHeight, alignment: .topLeading)
                .overlay(alignment: .topLeading) {
                    if let phase {
                        marker(phase: phase, width: width, height: fullHeight)
                    }
                }
                .clipShape(.rect(cornerRadius: BrowserRadius.card))
                .overlay {
                    RoundedRectangle(cornerRadius: BrowserRadius.card)
                        .strokeBorder(palette.secondaryText.opacity(0.2))
                }
        }
    }

    private func marker(phase: Double, width: CGFloat, height: CGFloat) -> some View {
        let progress = animates ? CGFloat(min(1, max(0, (phase - 0.55) / 0.85))) : 1
        let left = frame.page.horizontalCrop.lowerBound
        let origin = CGPoint(x: (frame.start.x - left) * width, y: (frame.start.y - frame.page.top) * height)
        let target = frame.end ?? frame.start
        let end = CGPoint(x: (target.x - left) * width, y: (target.y - frame.page.top) * height)
        let touch = CGPoint(x: origin.x + (end.x - origin.x) * progress,
                            y: origin.y + (end.y - origin.y) * progress)
        let pulse = animates ? 1 + 0.23 * sin(.pi * progress) : 1
        return ZStack(alignment: .topLeading) {
            if frame.end != nil {
                Path { path in
                    path.move(to: origin)
                    path.addLine(to: touch)
                }
                .stroke(Color.blue.opacity(0.72), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            Circle()
                .fill(Color.blue.opacity(0.25))
                .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                .overlay { Circle().strokeBorder(Color.blue, lineWidth: 1).padding(-2) }
                .frame(width: 18, height: 18)
                .scaleEffect(pulse)
                .position(touch)
        }
    }
}
