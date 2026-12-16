//
//  BrowserOnboardingSetupView.swift
//  Vela
//
//  Interactive 4-step first-launch setup wizard allowing new users to configure
//  language, appearance/theme/background, default search engine, and core
//  privacy/browsing habits with immediate live preview before entering Vela.
//

import SwiftUI
import UIKit

enum OnboardingSetupStep: Int, CaseIterable, Identifiable, Equatable {
    case welcomeLanguage = 0
    case appearance = 1
    case searchEngine = 2
    case browsingAndPrivacy = 3

    var id: Int { rawValue }

    var next: OnboardingSetupStep? {
        OnboardingSetupStep(rawValue: rawValue + 1)
    }

    var previous: OnboardingSetupStep? {
        OnboardingSetupStep(rawValue: rawValue - 1)
    }

    var isFirst: Bool { self == .welcomeLanguage }
    var isLast: Bool { self == .browsingAndPrivacy }

    var symbolName: String {
        switch self {
        case .welcomeLanguage: return "globe"
        case .appearance: return "paintpalette.fill"
        case .searchEngine: return "magnifyingglass"
        case .browsingAndPrivacy: return "shield.lefthalf.filled"
        }
    }

    var title: String {
        switch self {
        case .welcomeLanguage:
            return String(localized: "欢迎使用 Vela", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .appearance:
            return String(localized: "选择你喜欢的外观", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .searchEngine:
            return String(localized: "选择默认搜索引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .browsingAndPrivacy:
            return String(localized: "浏览习惯与隐私防护", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    var subtitle: String {
        switch self {
        case .welcomeLanguage:
            return String(localized: "轻量、私密且可高度定制的浏览器。先挑选界面语言，之后随时可在设置中修改。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .appearance:
            return String(localized: "切换浅色/深色、主题配色与全局背景，所有改动即时生效。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .searchEngine:
            return String(localized: "设定默认搜索引擎，并勾选地址栏快捷切换常用的引擎。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .browsingAndPrivacy:
            return String(localized: "按你的使用习惯微调布局、状态栏保护与安全隐私开关。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

enum OnboardingSetupCompletion: Equatable {
    case startBrowsing
    case openGestureGuide
}

struct BrowserOnboardingSetupView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var onComplete: (OnboardingSetupCompletion) -> Void

    @State private var step: OnboardingSetupStep
    @State private var transitionDirection: Int = 1

    init(
        initialStep: OnboardingSetupStep = .welcomeLanguage,
        onComplete: @escaping (OnboardingSetupCompletion) -> Void
    ) {
        _step = State(initialValue: initialStep)
        self.onComplete = onComplete
    }

    private var systemLocaleName: String {
        let systemLocale = AppLocalization.systemPreferredLocale()
        return systemLocale.localizedString(forIdentifier: systemLocale.identifier)
            ?? systemLocale.identifier
    }

    private var orderedBundledLanguages: [AppLanguage] {
        let priorityCodes = ["zh-Hans", "en", "zh-Hant-TW", "zh-Hant-HK", "ja", "ko"]
        let all = AppLanguage.bundledLanguages
        var ordered: [AppLanguage] = []
        for code in priorityCodes {
            if let match = all.first(where: { $0.id == code }) {
                ordered.append(match)
            }
        }
        for lang in all where !ordered.contains(lang) {
            ordered.append(lang)
        }
        return ordered
    }

    var body: some View {
        let _ = env.settings.appLanguage

        GeometryReader { proxy in
            let isCompactLandscape = proxy.size.height < 500 && proxy.size.width > proxy.size.height
            let isWide = horizontalSizeClass == .regular || proxy.size.width >= 680

            VStack(spacing: 0) {
                header(compact: isCompactLandscape)
                progressBar(compact: isCompactLandscape, isWide: isWide)

                ScrollView {
                    VStack(spacing: isCompactLandscape ? 14 : 20) {
                        stepHeading(compact: isCompactLandscape)
                        stepContent(isWide: isWide, compactLandscape: isCompactLandscape)
                    }
                    .frame(maxWidth: isWide ? 600 : .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, isWide ? 28 : 20)
                    .padding(.top, isCompactLandscape ? 4 : 10)
                    .padding(.bottom, 20)
                    .id(step)
                    .transition(stepTransition)
                }
                .scrollIndicators(.hidden)

                footer(compact: isCompactLandscape, isWide: isWide)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { AmbientBackgroundView() }
        .foregroundStyle(palette.primaryText)
        .tint(palette.accent)
    }

    // MARK: - Progress Bar

    private func progressBar(compact: Bool, isWide: Bool) -> some View {
        let fraction = CGFloat(step.rawValue + 1) / CGFloat(OnboardingSetupStep.allCases.count)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.secondaryText.opacity(0.14))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [palette.accent, palette.accent.opacity(0.78)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(12, geo.size.width * fraction))
            }
        }
        .frame(height: 3.5)
        .frame(maxWidth: isWide ? 600 : .infinity)
        .padding(.horizontal, isWide ? 28 : 20)
        .padding(.top, compact ? 2 : 4)
        .padding(.bottom, compact ? 2 : 4)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88), value: step)
        .accessibilityHidden(true)
    }

    // MARK: - Header

    private func header(compact: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: step.symbolName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accent)
                Text("Vela · 初始设置")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText.opacity(0.88))
                Text("\(step.rawValue + 1)/\(OnboardingSetupStep.allCases.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(palette.controlFill.opacity(0.75), in: Capsule())
            }

            Spacer(minLength: 8)

            Button {
                BrowserHaptics.lightImpact()
                onComplete(.startBrowsing)
            } label: {
                Text("跳过")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: compact ? 32 : 36)
                    .background(palette.controlFill.opacity(0.55), in: Capsule())
            }
            .buttonStyle(JellyPressButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, compact ? 4 : 8)
        .padding(.bottom, compact ? 2 : 6)
    }

    // MARK: - Step Heading

    private func stepHeading(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 10) {
            if step == .welcomeLanguage && !compact {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 68, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.12), radius: 12, y: 5)
                    .padding(.bottom, 2)
            }

            Text(step.title)
                .font(compact ? .title3.bold() : .title2.bold())
                .foregroundStyle(palette.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(step.subtitle)
                .font(compact ? .caption : .subheadline)
                .foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Step Content

    @ViewBuilder
    private func stepContent(isWide: Bool, compactLandscape: Bool) -> some View {
        switch step {
        case .welcomeLanguage:
            languageStepContent(isWide: isWide)
        case .appearance:
            appearanceStepContent(compactLandscape: compactLandscape)
        case .searchEngine:
            searchEngineStepContent(isWide: isWide)
        case .browsingAndPrivacy:
            browsingAndPrivacyStepContent
        }
    }

    // MARK: Step 1 · Welcome & Language

    private func languageStepContent(isWide: Bool) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: isWide ? 3 : 2
        )
        let selected = env.settings.appLanguage

        return VStack(spacing: 12) {
            languageTile(
                language: .system,
                title: String(localized: "跟随系统", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                subtitle: systemLocaleName,
                isSelected: selected == .system,
                fullWidth: true
            )

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(orderedBundledLanguages) { language in
                    languageTile(
                        language: language,
                        title: language.nativeName,
                        subtitle: language.localizedName(in: locale),
                        isSelected: selected == language,
                        fullWidth: false
                    )
                }
            }
        }
    }

    private func languageTile(
        language: AppLanguage,
        title: String,
        subtitle: String?,
        isSelected: Bool,
        fullWidth: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            guard env.settings.appLanguage != language else { return }
            BrowserHaptics.lightImpact()
            env.settings.setAppLanguage(language)
        } label: {
            HStack(spacing: 10) {
                if fullWidth {
                    Image(systemName: "globe")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : palette.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(
                            (isSelected ? palette.accent : palette.secondaryText).opacity(0.12),
                            in: Circle()
                        )
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, fullWidth ? 13 : 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardSurfaceFill, in: shape)
            .overlay {
                shape.strokeBorder(
                    isSelected ? palette.accent : palette.cardStroke,
                    lineWidth: isSelected ? 1.8 : 0.6
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Step 2 · Appearance & Theme

    private func appearanceStepContent(compactLandscape: Bool) -> some View {
        let backgroundImageStamp = env.settings.preferences.backgroundImageStamp

        return VStack(spacing: 14) {
            if compactLandscape {
                onboardingCard {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 14, height: 14)
                        Text("\(env.settings.appearanceMode.displayName) · \(palette.displayName) · \(env.settings.backgroundStyle.displayName)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                }
            } else {
                onboardingCard {
                    AppearanceLiveBrowserPreview(
                        appearanceMode: env.settings.appearanceMode,
                        palette: palette,
                        backgroundStyle: env.settings.backgroundStyle,
                        backgroundImageStamp: backgroundImageStamp
                    )
                }
            }

            onboardingCard(title: String(localized: "外观模式", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                Picker("外观模式", selection: Binding(
                    get: { env.settings.appearanceMode },
                    set: { newMode in
                        guard newMode != env.settings.appearanceMode else { return }
                        BrowserHaptics.selection()
                        env.settings.setAppearanceMode(newMode)
                    }
                )) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            onboardingCard(
                title: String(localized: "主题配色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                trailingValue: palette.displayName,
                contentPadding: EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0)
            ) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(BrowserPalette.all) { candidate in
                            let selected = env.settings.preferences.themePaletteId == candidate.id
                            PaletteTokenButton(
                                palette: candidate,
                                isSelected: selected
                            ) {
                                BrowserHaptics.selection()
                                withAnimation(BrowserMotion.press(reduceMotion)) {
                                    env.settings.update { $0.themePaletteId = candidate.id }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
            }

            onboardingCard(
                title: String(localized: "全局背景", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                trailingValue: env.settings.backgroundStyle.displayName,
                contentPadding: EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0)
            ) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 11) {
                        ForEach(BrowserBackgroundStyle.allCases) { style in
                            let selected = backgroundImageStamp == nil && env.settings.backgroundStyle == style
                            WallpaperThumbButton(
                                title: style.displayName,
                                isSelected: selected,
                                accent: palette.accent
                            ) {
                                BrowserHaptics.selection()
                                withAnimation(BrowserMotion.press(reduceMotion)) {
                                    if backgroundImageStamp != nil {
                                        BackgroundImageStore.clear()
                                        env.settings.update { $0.backgroundImageStamp = nil }
                                    }
                                    env.settings.backgroundStyle = style
                                }
                            } artwork: {
                                BackgroundSwatchFill(style: style)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
            }
        }
    }

    // MARK: Step 3 · Search Engine

    private func searchEngineStepContent(isWide: Bool) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: isWide ? 4 : 3
        )

        return VStack(spacing: 14) {
            onboardingCard(title: String(localized: "默认搜索引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(env.settings.preferences.searchEngine.selectableEngines) { engine in
                        let isSelected = env.settings.preferences.searchEngine.defaultSearchEngineId == engine.id
                        SettingsChoiceCard(
                            title: engine.name,
                            isSelected: isSelected
                        ) {
                            env.settings.setDefaultSearchEngine(id: engine.id)
                        } graphic: {
                            SearchEngineIconView(engine: engine, size: 34)
                        }
                    }
                }
            }

            onboardingCard(
                title: String(localized: "快捷切换栏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                subtitle: String(localized: "轻点地址栏左侧图标即可临时切换已启用的搜索引擎。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            ) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(BuiltInSearchEngineId.allCases) { engine in
                        let option = searchEngineOptions.first { $0.id == engine.rawValue }
                        let enabled = env.settings.preferences.searchEngine.enabledBuiltInEngineIds.contains(engine.rawValue)
                        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        Button {
                            BrowserHaptics.selection()
                            env.settings.setSearchEngineEnabled(!enabled, id: engine)
                        } label: {
                            VStack(spacing: 6) {
                                SearchEngineIconView(builtIn: engine, size: 28)
                                    .padding(2)
                                    .background(
                                        enabled ? Color.white.opacity(0.92) : Color.clear,
                                        in: Circle()
                                    )
                                    .opacity(enabled ? 1 : 0.45)

                                Text(option?.name ?? engine.rawValue)
                                    .font(.system(size: 12, weight: enabled ? .semibold : .medium))
                                    .foregroundStyle(enabled ? palette.onAccent : palette.secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .background(
                                enabled ? palette.accent : palette.controlFill.opacity(0.65),
                                in: shape
                            )
                            .overlay {
                                if !enabled && contrast == .increased {
                                    shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                                }
                            }
                            .contentShape(shape)
                        }
                        .buttonStyle(SettingsPressButtonStyle())
                        .accessibilityAddTraits(enabled ? .isSelected : [])
                    }
                }
            }
        }
    }

    // MARK: Step 4 · Browsing & Privacy Essentials

    private var browsingAndPrivacyStepContent: some View {
        let trackingLevel = env.settings.preferences.webSecurity.trackingProtection

        return VStack(spacing: 14) {
            onboardingCard(title: String(localized: "界面布局", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                HStack(spacing: 10) {
                    ForEach(InterfaceLayoutMode.allCases) { mode in
                        let isSelected = env.settings.interfaceLayout == mode
                        SettingsChoiceCard(
                            title: mode.displayName,
                            isSelected: isSelected
                        ) {
                            env.settings.interfaceLayout = mode
                        } graphic: {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(isSelected ? palette.accent : palette.secondaryText)
                                .frame(height: 32)
                        }
                    }
                }
            }

            onboardingCard(title: String(localized: "跟踪保护", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                HStack(spacing: 10) {
                    ForEach(TrackingProtectionLevel.allCases) { option in
                        let colors = trackingColors(for: option)
                        SettingsChoiceCard(
                            title: option.displayName,
                            symbol: trackingSymbol(for: option),
                            topHex: colors.top,
                            bottomHex: colors.bottom,
                            isSelected: option == trackingLevel
                        ) {
                            guard option != trackingLevel else { return }
                            env.services.contentBlocker.setTrackingProtection(option)
                        }
                    }
                }
            }

            onboardingCard(title: String(localized: "安全与浏览偏好", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                VStack(spacing: 11) {
                    onboardingToggleRow(
                        title: String(localized: "HTTPS 优先", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        detail: String(localized: "自动将网页升级为更安全的 HTTPS 连接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "lock.shield.fill",
                        tint: Color(uiColor: .systemGreen),
                        isOn: Binding(
                            get: { env.settings.preferences.webSecurity.httpsFirstNavigation },
                            set: { value in
                                BrowserHaptics.selection()
                                env.settings.update { $0.webSecurity.httpsFirstNavigation = value }
                            }
                        )
                    )
                    rowDivider
                    onboardingToggleRow(
                        title: String(localized: "WebRTC 防泄露", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        detail: String(localized: "避免网页通过实时通信接口暴露本机网络地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "network.badge.shield.half.filled",
                        tint: Color(uiColor: .systemBlue),
                        isOn: Binding(
                            get: { env.settings.webRTCProtectionEnabled },
                            set: { value in
                                BrowserHaptics.selection()
                                env.settings.webRTCProtectionEnabled = value
                            }
                        )
                    )
                    rowDivider
                    onboardingToggleRow(
                        title: String(localized: "全局顶部保护", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        detail: String(localized: "网页内容从状态栏下方开始，避免遮挡时间与图标", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "rectangle.topthird.inset.filled",
                        tint: Color(uiColor: .systemIndigo),
                        isOn: Binding(
                            get: { env.settings.preferences.topProtectionEnabled },
                            set: { value in
                                BrowserHaptics.selection()
                                env.settings.update { $0.topProtection = value }
                            }
                        )
                    )
                    rowDivider
                    onboardingToggleRow(
                        title: String(localized: "启动恢复标签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        detail: String(localized: "重新打开 Vela 时自动恢复上次未关闭的标签页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "arrow.counterclockwise",
                        tint: Color(uiColor: .systemTeal),
                        isOn: Binding(
                            get: { env.settings.preferences.restoreTabsOnLaunch },
                            set: { value in
                                BrowserHaptics.selection()
                                env.settings.update { $0.restoreTabsOnLaunch = value }
                            }
                        )
                    )
                    rowDivider
                    onboardingToggleRow(
                        title: String(localized: "无痕预览模糊", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        detail: String(localized: "在标签页总览中自动模糊无痕页面的卡片预览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "eyeglasses",
                        tint: Color(uiColor: .systemPurple),
                        isOn: Binding(
                            get: { env.settings.preferences.blurPrivateTabPreviews },
                            set: { value in
                                BrowserHaptics.selection()
                                env.settings.update { $0.blurPrivateTabPreviews = value }
                            }
                        )
                    )
                }
            }
        }
    }

    private func onboardingToggleRow(
        title: String,
        detail: String,
        symbol: String,
        tint: Color,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(colorScheme == .dark ? 0.24 : 0.14))
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(palette.accent)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(palette.separator)
            .frame(height: 0.5)
            .padding(.leading, 40)
    }

    private func trackingSymbol(for option: TrackingProtectionLevel) -> String {
        switch option {
        case .off: return "shield.slash"
        case .standard: return "shield.lefthalf.filled"
        case .strict: return "checkmark.shield.fill"
        }
    }

    private func trackingColors(for option: TrackingProtectionLevel) -> (top: UInt32, bottom: UInt32) {
        switch option {
        case .off: return (0x94A3B8, 0x64748B)
        case .standard: return (0x3B82F6, 0x2563EB)
        case .strict: return (0x10B981, 0x059669)
        }
    }

    // MARK: - Footer

    private func footer(compact: Bool, isWide: Bool) -> some View {
        VStack(spacing: compact ? 8 : 11) {
            pager

            if compact {
                HStack(spacing: 10) {
                    if !step.isFirst {
                        backButton
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background(palette.controlFill.opacity(0.65), in: Capsule())
                    }
                    if step.isLast {
                        secondaryTourButton(height: 44)
                    }
                    primaryButton(minHeight: 44)
                }
            } else {
                primaryButton(minHeight: 50)
                if step.isLast {
                    secondaryTourButton(height: 42)
                }
                backButton
            }
        }
        .frame(maxWidth: isWide ? 420 : 360)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, compact ? 6 : 10)
        .padding(.bottom, compact ? 8 : 12)
    }

    private var pager: some View {
        HStack(spacing: 7) {
            ForEach(OnboardingSetupStep.allCases) { candidate in
                Button {
                    jumpToStep(candidate)
                } label: {
                    Capsule()
                        .fill(candidate == step ? palette.accent : palette.secondaryText.opacity(0.24))
                        .frame(width: candidate == step ? 28 : 7, height: 7)
                }
                .buttonStyle(.plain)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(step.rawValue + 1) 步，共 \(OnboardingSetupStep.allCases.count) 步")
    }

    private func primaryButton(minHeight: CGFloat) -> some View {
        Button {
            BrowserHaptics.lightImpact()
            if let next = step.next {
                jumpToStep(next)
            } else {
                onComplete(.startBrowsing)
            }
        } label: {
            HStack(spacing: 7) {
                Text(
                    step.isLast
                        ? String(localized: "开始浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                        : String(localized: "下一步", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                )
                .font(.headline)
                Image(systemName: step.isLast ? "sparkles" : "arrow.right")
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
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
            }
            .shadow(color: palette.accent.opacity(colorScheme == .dark ? 0.34 : 0.22), radius: 14, y: 6)
        }
        .buttonStyle(JellyPressButtonStyle())
    }

    private func secondaryTourButton(height: CGFloat) -> some View {
        Button {
            BrowserHaptics.lightImpact()
            onComplete(.openGestureGuide)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "book.pages.fill")
                    .font(.caption.weight(.semibold))
                Text("顺便看看手势指南")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(palette.accent)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(
                palette.accent.opacity(colorScheme == .dark ? 0.18 : 0.11),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(palette.accent.opacity(0.24), lineWidth: 0.7)
            }
        }
        .buttonStyle(JellyPressButtonStyle())
    }

    private var backButton: some View {
        Button("上一步") {
            if let prev = step.previous {
                jumpToStep(prev)
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(palette.secondaryText)
        .frame(minHeight: 30)
        .disabled(step.isFirst)
        .opacity(step.isFirst ? 0 : 1)
        .accessibilityHidden(step.isFirst)
    }

    // MARK: - Helpers

    private var cardSurfaceFill: Color {
        Color(uiColor: .secondarySystemGroupedBackground).opacity(colorScheme == .dark ? 0.82 : 0.90)
    }

    private func onboardingCard<Content: View>(
        title: String? = nil,
        subtitle: String? = nil,
        trailingValue: String? = nil,
        contentPadding: EdgeInsets = EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14),
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Spacer(minLength: 8)
                        if let trailingValue {
                            Text(trailingValue)
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
            }

            content()
                .padding(title == nil ? EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14) : contentPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurfaceFill, in: shape)
        .overlay {
            shape.strokeBorder(palette.cardStroke, lineWidth: 0.6)
        }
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
                .combined(with: .scale(scale: 0.98))
        )
    }

    private func jumpToStep(_ target: OnboardingSetupStep) {
        guard target != step else { return }
        transitionDirection = target.rawValue > step.rawValue ? 1 : -1
        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88)) {
            step = target
        }
    }
}
