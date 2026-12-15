//
//  AppearanceSettingsView.swift
//  Vela
//
//  Refined iOS-craft appearance studio: unified live browser preview,
//  precision horizontal palette & wallpaper galleries, and cleanly layered
//  home-page & icon controls.
//

import SwiftUI
import UIKit
import PhotosUI

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showPhotoPicker = false

    private var backgroundImageStamp: Double? {
        env.settings.preferences.backgroundImageStamp
    }

    private var activeAppearanceMode: AppearanceMode {
        env.settings.appearanceMode
    }

    private var activeBackgroundName: String {
        if backgroundImageStamp != nil {
            return "自定义壁纸"
        }
        return env.settings.backgroundStyle.displayName
    }

    private var surfaceCharacterName: String {
        switch palette.visualStyle.surface {
        case .glass: return "通透玻璃"
        case .soft: return "柔光材质"
        case .paper: return "温润纸感"
        }
    }

    var body: some View {
        List {
            // MARK: 1. 实时预览与外观模式
            Section {
                VStack(spacing: 14) {
                    AppearanceLiveBrowserPreview(
                        appearanceMode: activeAppearanceMode,
                        palette: palette,
                        backgroundStyle: env.settings.backgroundStyle,
                        backgroundImageStamp: backgroundImageStamp
                    )

                    HStack(spacing: 8) {
                        Text("\(activeAppearanceMode.displayName) · \(palette.displayName) · \(activeBackgroundName)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Text(surfaceCharacterName)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                palette.accent.opacity(colorScheme == .dark ? 0.18 : 0.10),
                                in: Capsule()
                            )
                    }
                    .padding(.horizontal, 2)
                }
                .listRowInsets(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))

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
                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            }

            // MARK: 2. 主题配色
            Section {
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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .listRowInsets(EdgeInsets())
            } header: {
                HStack {
                    Text("主题配色")
                    Spacer()
                    Text(palette.displayName)
                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .font(.footnote.weight(.medium))
                .textCase(nil)
            }

            // MARK: 3. 全局背景
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 11) {
                        if let customImage = BackgroundImageStore.load(stamp: backgroundImageStamp) {
                            WallpaperThumbButton(
                                title: String(localized: "自定义", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                                isSelected: true,
                                accent: palette.accent
                            ) {
                                showPhotoPicker = true
                            } artwork: {
                                Image(uiImage: customImage)
                                    .resizable()
                                    .scaledToFill()
                            }
                        }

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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .listRowInsets(EdgeInsets())

                Button {
                    showPhotoPicker = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .frame(width: 24)
                        Text(backgroundImageStamp == nil ? String(localized: "从相册选择壁纸", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "更换自定义壁纸", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                }

                if backgroundImageStamp != nil {
                    Button(role: .destructive) {
                        BrowserHaptics.selection()
                        withAnimation(BrowserMotion.press(reduceMotion)) {
                            BackgroundImageStore.clear()
                            env.settings.update { $0.backgroundImageStamp = nil }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "trash")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 24)
                            Text("移除自定义壁纸")
                        }
                    }
                } else if env.settings.backgroundStyle != palette.visualStyle.recommendedBackground {
                    let recommended = palette.visualStyle.recommendedBackground
                    Button {
                        BrowserHaptics.selection()
                        withAnimation(BrowserMotion.press(reduceMotion)) {
                            env.settings.backgroundStyle = recommended
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(palette.accent)
                                .frame(width: 24)
                            Text("应用「\(palette.displayName)」配套背景")
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            Text(recommended.displayName)
                                .font(.subheadline)
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                    }
                }
            } header: {
                HStack {
                    Text("全局背景")
                    Spacer()
                    Text(activeBackgroundName)
                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .font(.footnote.weight(.medium))
                .textCase(nil)
            }

            // MARK: 4. 主页与图标
            Section {
                NavigationLink {
                    CustomHomeSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: env.settings.customHome.mode.symbolName)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .frame(width: 24)
                        Text("主页样式")
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Text(env.settings.customHome.mode.displayName)
                            .font(.subheadline)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                }

                HStack(spacing: 12) {
                    Text("图标形状")
                        .font(.body)
                        .foregroundStyle(palette.primaryText)
                    Spacer(minLength: 12)
                    Picker("图标形状", selection: Binding(
                        get: { env.settings.preferences.homeTileShape ?? "rounded" },
                        set: { value in
                            BrowserHaptics.selection()
                            env.settings.update { $0.homeTileShape = value }
                        }
                    )) {
                        Text("圆角").tag("rounded")
                        Text("圆形").tag("circle")
                        Text("方角").tag("square")
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 196)
                }

                Toggle(isOn: Binding(
                    get: { env.settings.preferences.homeTileShowsTitle ?? false },
                    set: { value in env.settings.update { $0.homeTileShowsTitle = value } }
                )) {
                    Text("显示图标名称")
                        .font(.body)
                        .foregroundStyle(palette.primaryText)
                }
                .tint(palette.accent)

                VStack(spacing: 8) {
                    HStack {
                        Text("图标大小")
                            .font(.body)
                        Spacer()
                        Text("\(Int(env.settings.preferences.homeTileIconSize ?? 40)) pt")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    HStack(spacing: 10) {
                        Image(systemName: "square.grid.3x3")
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                        Slider(
                            value: Binding(
                                get: { env.settings.preferences.homeTileIconSize ?? 40 },
                                set: { newValue in env.settings.update { $0.homeTileIconSize = newValue } }
                            ),
                            in: 28...64,
                            step: 2
                        )
                        .tint(palette.accent)
                        Image(systemName: "square.grid.2x2")
                            .font(.subheadline)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                }
                .padding(.vertical, 2)

                VStack(spacing: 8) {
                    HStack {
                        Text("图标间距")
                            .font(.body)
                        Spacer()
                        Text("\(Int(env.settings.preferences.homeTileSpacing ?? 12)) pt")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.right.and.line.vertical.and.arrow.left")
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                        Slider(
                            value: Binding(
                                get: { env.settings.preferences.homeTileSpacing ?? 12 },
                                set: { newValue in env.settings.update { $0.homeTileSpacing = newValue } }
                            ),
                            in: 8...28,
                            step: 2
                        )
                        .tint(palette.accent)
                        Image(systemName: "arrow.left.and.line.vertical.and.arrow.right")
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("主页与图标")
                    .font(.footnote.weight(.medium))
                    .textCase(nil)
            }
        }
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .sheet(isPresented: $showPhotoPicker) {
            PhotoLibraryPicker { image in
                saveBackgroundImage(image)
            }
        }
    }

    private func saveBackgroundImage(_ image: UIImage) {
        guard let stamp = BackgroundImageStore.save(image) else { return }
        env.settings.update { $0.backgroundImageStamp = stamp }
    }
}

// MARK: - Live Browser Studio Preview

private struct AppearanceLiveBrowserPreview: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var systemColorScheme

    let appearanceMode: AppearanceMode
    let palette: BrowserPalette
    let backgroundStyle: BrowserBackgroundStyle
    let backgroundImageStamp: Double?

    private static let sampleIcons: [(String, UInt32, String)] = [
        ("V", 0x2563EB, "Vela"),
        ("G", 0x059669, "GitHub"),
        ("W", 0x4F46E5, "Wiki"),
        ("N", 0xD97706, "阅读")
    ]

    private var previewScheme: ColorScheme {
        switch appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return systemColorScheme
        }
    }

    private var isDark: Bool {
        previewScheme == .dark
    }

    var body: some View {
        let tokens = palette.tokens(for: previewScheme)
        let preferences = env.settings.preferences
        let rawIconSize = CGFloat(preferences.homeTileIconSize ?? 40)
        let previewIconSize = max(24, min(38, rawIconSize * 0.72))
        let rawSpacing = CGFloat(preferences.homeTileSpacing ?? 12)
        let previewSpacing = max(8, min(18, rawSpacing * 0.8))
        let previewRadius = HomeTileStyle.cornerRadius(
            shape: preferences.homeTileShape,
            iconSize: previewIconSize
        ) ?? (previewIconSize / 2)
        let showsTitle = preferences.homeTileShowsTitle ?? false
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        ZStack {
            previewBackdrop(tokens: tokens)

            VStack(spacing: 0) {
                // Miniature iOS status bar
                HStack {
                    Text("9:41")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "wifi")
                        Image(systemName: "battery.100")
                    }
                    .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(statusForeground(tokens: tokens))
                .padding(.horizontal, 16)
                .padding(.top, 10)

                Spacer(minLength: 8)

                // Wordmark & live home icon strip
                VStack(spacing: 12) {
                    Text("Vela")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(statusForeground(tokens: tokens).opacity(0.92))

                    HStack(spacing: previewSpacing) {
                        ForEach(Self.sampleIcons, id: \.0) { letter, hex, label in
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: previewRadius, style: .continuous)
                                    .fill(Color(velaHex: hex).gradient)
                                    .frame(width: previewIconSize, height: previewIconSize)
                                    .overlay {
                                        Text(letter)
                                            .font(.system(size: previewIconSize * 0.42, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                    }
                                    .shadow(color: .black.opacity(isDark ? 0.25 : 0.10), radius: 4, y: 2)

                                if showsTitle {
                                    Text(label)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(statusForeground(tokens: tokens).opacity(0.82))
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 10)

                // Floating glass omnibox chrome matching Vela's bottom bar
                HStack(spacing: 8) {
                    Circle()
                        .fill(tokens.chrome.opacity(0.92))
                        .frame(width: 28, height: 28)
                        .overlay {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(tokens.secondaryText)
                        }
                        .overlay {
                            Circle().strokeBorder(tokens.cardStroke, lineWidth: 0.5)
                        }

                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(tokens.accent)
                        Text("vela.browser")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(tokens.primaryText.opacity(0.85))
                        Spacer(minLength: 4)
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(tokens.secondaryText, lineWidth: 1.1)
                            .frame(width: 13, height: 13)
                            .overlay {
                                Text("3")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(tokens.secondaryText)
                            }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(tokens.chrome.opacity(0.94), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(tokens.cardStroke, lineWidth: 0.5)
                    }

                    Circle()
                        .fill(tokens.accent)
                        .frame(width: 28, height: 28)
                        .overlay {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(tokens.onAccent)
                        }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .frame(height: 196)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.5)
        }
        .environment(\.colorScheme, previewScheme)
    }

    @ViewBuilder
    private func previewBackdrop(tokens: BrowserColorTokens) -> some View {
        if let image = BackgroundImageStore.load(stamp: backgroundImageStamp) {
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                Color.black.opacity(isDark ? 0.34 : 0.16)
            }
        } else if backgroundStyle == .solid {
            tokens.surface
        } else {
            ZStack {
                BackgroundSwatchFill(style: backgroundStyle, forceDark: isDark)
                if isDark {
                    Color.black.opacity(0.32)
                }
            }
        }
    }

    private func statusForeground(tokens: BrowserColorTokens) -> Color {
        if backgroundImageStamp != nil || backgroundStyle == .onyx {
            return .white
        }
        return tokens.primaryText
    }
}

// MARK: - Precision Palette Token

private struct PaletteTokenButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let palette: BrowserPalette
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let tokens = palette.tokens(for: colorScheme)
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    // Outer selection ring with breathing gap
                    Circle()
                        .strokeBorder(
                            isSelected ? tokens.accent : Color.clear,
                            lineWidth: 2
                        )
                        .frame(width: 50, height: 50)

                    // Dual-tone palette disc
                    ZStack {
                        Circle()
                            .fill(tokens.surface)
                        Circle()
                            .trim(from: 0, to: 0.58)
                            .fill(tokens.accent)
                            .rotationEffect(.degrees(-135))
                        Circle()
                            .fill(tokens.accent)
                            .frame(width: 24, height: 24)
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    }
                }
                .animation(BrowserMotion.press(reduceMotion), value: isSelected)

                Text(palette.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? tokens.accent : Color(uiColor: .secondaryLabel))
                    .lineLimit(1)
            }
            .frame(width: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Portrait Wallpaper Gallery Thumbnail

private struct WallpaperThumbButton<Artwork: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: String
    let isSelected: Bool
    let accent: Color
    let action: () -> Void
    @ViewBuilder let artwork: () -> Artwork

    var body: some View {
        let thumbShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let ringShape = RoundedRectangle(cornerRadius: 15, style: .continuous)

        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    artwork()
                        .frame(width: 54, height: 72)
                        .clipShape(thumbShape)
                        .overlay {
                            thumbShape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, accent)
                            .padding(4)
                    }
                }
                .padding(3)
                .overlay {
                    if isSelected {
                        ringShape.strokeBorder(accent, lineWidth: 2)
                    }
                }
                .animation(BrowserMotion.press(reduceMotion), value: isSelected)

                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? accent : Color(uiColor: .secondaryLabel))
                    .lineLimit(1)
            }
            .frame(width: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Background Gradient Fill

private struct BackgroundSwatchFill: View {
    var style: BrowserBackgroundStyle
    var forceDark: Bool? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool {
        forceDark ?? (colorScheme == .dark)
    }

    var body: some View {
        if style == .solid {
            isDark ? Color(white: 0.08) : Color(white: 0.98)
        } else {
            LinearGradient(
                colors: colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var colors: [Color] {
        switch style {
        case .nightSky:
            return isDark
                ? [Color(velaHex: 0x1E2942), Color(velaHex: 0x2B2145), Color(velaHex: 0x17313B)]
                : [Color(velaHex: 0xDDE7FF), Color(velaHex: 0xCBB9EA), Color(velaHex: 0xA8D5DB)]
        case .pearl:
            return isDark
                ? [Color(velaHex: 0x2C2520), Color(velaHex: 0x2E2229), Color(velaHex: 0x1E2C2B)]
                : [Color(velaHex: 0xFFF3DE), Color(velaHex: 0xEBCDDC), Color(velaHex: 0xC9E2DF)]
        case .forest:
            return isDark
                ? [Color(velaHex: 0x182A20), Color(velaHex: 0x163229), Color(velaHex: 0x10251F)]
                : [Color(velaHex: 0xDCEBCD), Color(velaHex: 0x92BFA8), Color(velaHex: 0x4D9278)]
        case .desert:
            return isDark
                ? [Color(velaHex: 0x33271A), Color(velaHex: 0x2D2019), Color(velaHex: 0x201813)]
                : [Color(velaHex: 0xF5DFB4), Color(velaHex: 0xDCB49A), Color(velaHex: 0xB9906D)]
        case .solid:
            return [isDark ? Color(white: 0.08) : Color(white: 0.98)]
        case .onyx:
            return [
                Color(red: 0.42, green: 0.44, blue: 0.48),
                Color(red: 0.22, green: 0.23, blue: 0.26),
                Color(red: 0.09, green: 0.10, blue: 0.11)
            ]
        case .sunrise:
            return [
                Color(red: 1.00, green: 0.91, blue: 0.81),
                Color(red: 1.00, green: 0.82, blue: 0.65),
                Color(red: 1.00, green: 0.76, blue: 0.56)
            ]
        case .sunset:
            return [
                Color(red: 1.00, green: 0.88, blue: 0.86),
                Color(red: 1.00, green: 0.71, blue: 0.71),
                Color(red: 1.00, green: 0.64, blue: 0.66)
            ]
        case .lime:
            return [
                Color(red: 0.90, green: 0.96, blue: 0.79),
                Color(red: 0.73, green: 0.87, blue: 0.53),
                Color(red: 0.66, green: 0.83, blue: 0.43)
            ]
        case .aurora:
            return [
                Color(red: 0.79, green: 0.95, blue: 0.91),
                Color(red: 0.52, green: 0.84, blue: 0.75),
                Color(red: 0.40, green: 0.78, blue: 0.69)
            ]
        case .glacier:
            return [
                Color(red: 0.78, green: 0.89, blue: 0.97),
                Color(red: 0.50, green: 0.71, blue: 0.91),
                Color(red: 0.37, green: 0.62, blue: 0.87)
            ]
        case .violet:
            return [
                Color(red: 0.85, green: 0.80, blue: 0.97),
                Color(red: 0.67, green: 0.57, blue: 0.92),
                Color(red: 0.58, green: 0.48, blue: 0.88)
            ]
        case .colorful:
            return [
                Color(red: 1.00, green: 0.78, blue: 0.85),
                Color(red: 0.64, green: 0.95, blue: 0.89),
                Color(red: 0.60, green: 0.82, blue: 0.98),
                Color(red: 0.82, green: 0.74, blue: 0.98)
            ]
        }
    }
}

// MARK: - Photo picker

struct PhotoLibraryPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private var parent: PhotoLibraryPicker

        init(parent: PhotoLibraryPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.dismiss()
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let image = object as? UIImage else { return }
                Task { @MainActor in
                    self.parent.onImage(image)
                }
            }
        }
    }
}
