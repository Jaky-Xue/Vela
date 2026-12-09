//
//  AppearanceSettingsView.swift
//  Vela
//
//  Native iOS-style appearance customization: 3-card device mode previews,
//  clean palette & background galleries, flat layered photo buttons, and
//  live home-tile shape & spacing controls.
//

import SwiftUI
import UIKit
import PhotosUI

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var showPhotoPicker = false

    private var backgroundImageStamp: Double? {
        env.settings.preferences.backgroundImageStamp
    }

    private let swatchColumns = [
        GridItem(.adaptive(minimum: 74, maximum: 110), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: 外观模式
            Section {
                AppearanceModeCardStrip()
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                Text("外观模式")
            }

            // MARK: 主题配色
            Section {
                LazyVGrid(columns: swatchColumns, spacing: 10) {
                    ForEach(BrowserPalette.all) { candidate in
                        let selected = env.settings.preferences.themePaletteId == candidate.id
                        SettingsChoiceCard(
                            title: candidate.displayName,
                            isSelected: selected,
                            accentColor: candidate.light.accent
                        ) {
                            env.settings.update { $0.themePaletteId = candidate.id }
                        } graphic: {
                            PaletteCharacterSwatch(palette: candidate)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("主题配色")
            }

            // MARK: 全局背景
            Section {
                VStack(spacing: 12) {
                    if let image = BackgroundImageStore.load(stamp: backgroundImageStamp) {
                        ZStack(alignment: .bottomTrailing) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 136)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                            Label("自定义壁纸", systemImage: "photo.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.5), in: Capsule())
                                .padding(10)
                        }
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: backgroundImageStamp == nil ? "相册选图" : "更换壁纸",
                            symbol: "photo.on.rectangle.angled",
                            tone: .accent,
                            compact: true
                        ) {
                            showPhotoPicker = true
                        }

                        if backgroundImageStamp != nil {
                            SettingsSolidButton(
                                title: "移除图片",
                                symbol: "trash",
                                tone: .destructiveTinted,
                                compact: true
                            ) {
                                BackgroundImageStore.clear()
                                env.settings.update { $0.backgroundImageStamp = nil }
                            }
                        } else if env.settings.backgroundStyle != palette.visualStyle.recommendedBackground {
                            SettingsSolidButton(
                                title: "配套 · \(palette.visualStyle.recommendedBackground.displayName)",
                                symbol: "wand.and.stars",
                                tone: .tinted,
                                compact: true
                            ) {
                                env.settings.backgroundStyle = palette.visualStyle.recommendedBackground
                            }
                        }
                    }

                    LazyVGrid(columns: swatchColumns, spacing: 10) {
                        ForEach(BrowserBackgroundStyle.allCases) { style in
                            let selected = backgroundImageStamp == nil && env.settings.backgroundStyle == style
                            SettingsChoiceCard(
                                title: style.displayName,
                                isSelected: selected
                            ) {
                                if backgroundImageStamp != nil {
                                    BackgroundImageStore.clear()
                                    env.settings.update { $0.backgroundImageStamp = nil }
                                }
                                env.settings.backgroundStyle = style
                            } graphic: {
                                BackgroundStyleSwatch(style: style)
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("全局背景")
            }

            // MARK: 主页样式
            Section {
                NavigationLink {
                    CustomHomeSettingsView()
                } label: {
                    HStack {
                        Label("自定义主页", systemImage: env.settings.customHome.mode.symbolName)
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Text(env.settings.customHome.mode.displayName)
                            .font(.subheadline)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                }
            } header: {
                Text("主页")
            } footer: {
                Text("支持原生图标页、自定义 HTML 页面或自定义起始网址。")
            }

            // MARK: 主页图标
            Section {
                HomeIconDesignPreview()
                    .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
            } header: {
                Text("主页图标")
            }

            Section {
                HStack(spacing: 10) {
                    shapeChoiceCard(title: "圆角", tag: "rounded", radius: 10)
                    shapeChoiceCard(title: "圆形", tag: "circle", radius: 17)
                    shapeChoiceCard(title: "方角", tag: "square", radius: 4)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            Section {
                SettingsToggleRow(
                    title: "显示图标名称",
                    subtitle: "在主页快捷图标下方显示网站名称",
                    symbol: "textformat.abc",
                    isOn: Binding(
                        get: { env.settings.preferences.homeTileShowsTitle ?? false },
                        set: { value in env.settings.update { $0.homeTileShowsTitle = value } }
                    )
                )

                VStack(spacing: 6) {
                    HStack {
                        Text("图标大小")
                            .font(.body)
                        Spacer()
                        Text("\(Int(env.settings.preferences.homeTileIconSize ?? 40)) pt")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    Slider(
                        value: Binding(
                            get: { env.settings.preferences.homeTileIconSize ?? 40 },
                            set: { newValue in env.settings.update { $0.homeTileIconSize = newValue } }
                        ),
                        in: 28...64,
                        step: 2
                    )
                    .tint(palette.accent)
                }
                .padding(.vertical, 2)

                VStack(spacing: 6) {
                    HStack {
                        Text("图标间距")
                            .font(.body)
                        Spacer()
                        Text("\(Int(env.settings.preferences.homeTileSpacing ?? 12)) pt")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    Slider(
                        value: Binding(
                            get: { env.settings.preferences.homeTileSpacing ?? 12 },
                            set: { newValue in env.settings.update { $0.homeTileSpacing = newValue } }
                        ),
                        in: 8...28,
                        step: 2
                    )
                    .tint(palette.accent)
                }
                .padding(.vertical, 2)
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

    private func shapeChoiceCard(title: String, tag: String, radius: CGFloat) -> some View {
        let current = env.settings.preferences.homeTileShape ?? "rounded"
        let selected = current == tag
        return SettingsChoiceCard(
            title: title,
            isSelected: selected
        ) {
            env.settings.update { $0.homeTileShape = tag }
        } graphic: {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(selected ? palette.accent : Color(uiColor: .tertiarySystemFill))
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: "globe")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selected ? palette.onAccent : palette.secondaryText)
                }
        }
    }

    private func saveBackgroundImage(_ image: UIImage) {
        guard let stamp = BackgroundImageStore.save(image) else { return }
        env.settings.update { $0.backgroundImageStamp = stamp }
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

// MARK: - 3-Card Visual Appearance Mode Selector

private struct AppearanceModeCardStrip: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            modeCard(.system, title: "跟随系统") {
                HStack(spacing: 0) {
                    miniPhonePreview(tokens: palette.tokens(for: .light))
                    miniPhonePreview(tokens: palette.tokens(for: .dark))
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            modeCard(.light, title: "浅色") {
                miniPhonePreview(tokens: palette.tokens(for: .light))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            modeCard(.dark, title: "深色") {
                miniPhonePreview(tokens: palette.tokens(for: .dark))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func modeCard<Preview: View>(
        _ mode: AppearanceMode,
        title: String,
        @ViewBuilder preview: @escaping () -> Preview
    ) -> some View {
        let selected = env.settings.appearanceMode == mode
        return SettingsChoiceCard(
            title: title,
            isSelected: selected
        ) {
            guard mode != env.settings.appearanceMode else { return }
            env.settings.setAppearanceMode(mode)
        } graphic: {
            preview()
                .frame(height: 56)
                .frame(maxWidth: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
        }
    }

    private func miniPhonePreview(tokens: BrowserColorTokens) -> some View {
        VStack(spacing: 4) {
            Spacer(minLength: 4)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(tokens.accent.opacity(0.22))
                .frame(height: 12)
                .padding(.horizontal, 6)
            Spacer(minLength: 2)
            HStack(spacing: 3) {
                Capsule().fill(tokens.controlFill).frame(height: 9)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(tokens.chrome, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tokens.surface)
    }
}

// MARK: - Background swatch

private struct BackgroundStyleSwatch: View {
    var style: BrowserBackgroundStyle
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if style == .solid {
                colorScheme == .dark ? Color.black : Color.white
            } else {
                LinearGradient(
                    colors: colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }

    private var colors: [Color] {
        switch style {
        case .nightSky: return [Color(velaHex: 0xDDE7FF), Color(velaHex: 0xCBB9EA), Color(velaHex: 0xA8D5DB)]
        case .pearl: return [Color(velaHex: 0xFFF3DE), Color(velaHex: 0xEBCDDC), Color(velaHex: 0xC9E2DF)]
        case .forest: return [Color(velaHex: 0xDCEBCD), Color(velaHex: 0x92BFA8), Color(velaHex: 0x4D9278)]
        case .desert: return [Color(velaHex: 0xF5DFB4), Color(velaHex: 0xDCB49A), Color(velaHex: 0xB9906D)]
        case .solid: return [colorScheme == .dark ? .black : .white]
        case .onyx:
            return [
                Color(red: 0.46, green: 0.48, blue: 0.51),
                Color(red: 0.24, green: 0.25, blue: 0.28),
                Color(red: 0.10, green: 0.11, blue: 0.12)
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

// MARK: - Home icon preview

private struct HomeIconDesignPreview: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    private static let sampleTiles: [(String, UInt32)] = [
        ("V", 0x2563EB),
        ("G", 0x16A34A),
        ("S", 0xEA580C),
        ("B", 0x7C3AED)
    ]

    var body: some View {
        let preferences = env.settings.preferences
        let iconSize = CGFloat(preferences.homeTileIconSize ?? 40)
        let spacing = CGFloat(preferences.homeTileSpacing ?? 12)
        let cellWidth = HomeTileStyle.cellWidth(iconSize: iconSize)
        let cornerRadius = HomeTileStyle.cornerRadius(
            shape: preferences.homeTileShape,
            iconSize: iconSize
        )
        let showsTitleByDefault = preferences.homeTileShowsTitle ?? false
        let favorites = env.homeFavorites.favorites

        if favorites.isEmpty {
            HStack(spacing: spacing) {
                ForEach(Self.sampleTiles, id: \.0) { letter, hex in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: cornerRadius ?? (iconSize / 2), style: .continuous)
                            .fill(Color(velaHex: hex))
                            .frame(width: iconSize, height: iconSize)
                            .overlay {
                                Text(letter)
                                    .font(.system(size: iconSize * 0.42, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                            }
                        if showsTitleByDefault {
                            Text("示例")
                                .font(.caption2)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        } else {
            let anyTitleShown = favorites.contains {
                $0.showsTitle ?? showsTitleByDefault
            }
            let rowHeight = iconSize + (anyTitleShown ? 32 : 10)
            GeometryReader { geo in
                let fitting = HomeTileStyle.columnCount(
                    width: geo.size.width,
                    iconSize: iconSize,
                    spacing: spacing
                )
                let visible = Array(favorites.prefix(max(1, fitting)))
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(visible) { favorite in
                        HomeFavoriteTile(
                            favorite: favorite,
                            showsTitle: favorite.showsTitle ?? showsTitleByDefault,
                            iconSize: iconSize,
                            cornerRadius: cornerRadius,
                            titleColor: palette.primaryText
                        )
                        .frame(width: cellWidth)
                    }
                }
                .frame(width: geo.size.width, alignment: .leading)
            }
            .frame(height: rowHeight)
        }
    }
}

/// Clean dual-tone palette preview swatch without dots, sparkles, or drop shadows.
private struct PaletteCharacterSwatch: View {
    var palette: BrowserPalette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = palette.tokens(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(spacing: 0) {
            tokens.accent
                .frame(height: 28)
            tokens.chrome
                .frame(height: 16)
        }
        .frame(width: 44, height: 44)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}
