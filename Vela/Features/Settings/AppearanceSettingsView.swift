//
//  AppearanceSettingsView.swift
//  Vela
//
//  Visual-first appearance customization: direct 3-card mode previews, a
//  rounded-square palette gallery, a luminous background swatch grid with
//  solid photo-picker buttons, and live home-tile shape & size controls.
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
            // MARK: 外观模式 (Visual 3-card device selector)
            Section {
                AppearanceModeCardStrip()
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                Text("外观模式")
            }

            // MARK: 主题配色 (Direct rounded-square visual gallery)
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
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("主题配色")
            }

            // MARK: 全局背景 (Visual swatch grid + solid photo actions)
            Section {
                VStack(spacing: 12) {
                    if let image = BackgroundImageStore.load(stamp: backgroundImageStamp) {
                        ZStack(alignment: .bottomTrailing) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 132)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            SettingsStatusCapsule(text: "自定义壁纸", color: .white, symbol: "photo.fill")
                                .background(Color.black.opacity(0.45), in: Capsule())
                                .padding(10)
                        }
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: backgroundImageStamp == nil ? "相册选图" : "更换壁纸",
                            symbol: "photo.on.rectangle.angled",
                            tone: .solid(topHex: 0x0EA5E9, bottomHex: 0x0284C7),
                            compact: true
                        ) {
                            showPhotoPicker = true
                        }

                        if backgroundImageStamp != nil {
                            SettingsSolidButton(
                                title: "移除图片",
                                symbol: "trash",
                                tone: .destructive,
                                compact: true
                            ) {
                                BackgroundImageStore.clear()
                                env.settings.update { $0.backgroundImageStamp = nil }
                            }
                        } else if env.settings.backgroundStyle != palette.visualStyle.recommendedBackground {
                            SettingsSolidButton(
                                title: "配套 · \(palette.visualStyle.recommendedBackground.displayName)",
                                symbol: "sparkles",
                                tone: .solid(topHex: 0x8B5CF6, bottomHex: 0x6D28D9),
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
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("全局背景")
            }

            // MARK: 主页图标 (Live preview + visual shape cards + sliders)
            Section {
                HomeIconDesignPreview()
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

                HStack(spacing: 10) {
                    shapeChoiceCard(title: "圆角", tag: "rounded", radius: 10)
                    shapeChoiceCard(title: "圆形", tag: "circle", radius: 18)
                    shapeChoiceCard(title: "方角", tag: "square", radius: 3)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                Toggle("显示图标名称", isOn: Binding(
                    get: { env.settings.preferences.homeTileShowsTitle ?? false },
                    set: { value in env.settings.update { $0.homeTileShowsTitle = value } }
                ))
                .tint(palette.accent)

                VStack(spacing: 6) {
                    HStack {
                        Label("图标大小", systemImage: "square.resize")
                            .font(.subheadline)
                        Spacer()
                        SettingsStatusCapsule(
                            text: "\(Int(env.settings.preferences.homeTileIconSize ?? 40)) pt",
                            color: palette.accent
                        )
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

                VStack(spacing: 6) {
                    HStack {
                        Label("图标间距", systemImage: "arrow.left.and.right")
                            .font(.subheadline)
                        Spacer()
                        SettingsStatusCapsule(
                            text: "\(Int(env.settings.preferences.homeTileSpacing ?? 12)) pt",
                            color: palette.accent
                        )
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
            } header: {
                Text("主页图标")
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
                .fill(
                    LinearGradient(
                        colors: selected
                            ? [palette.accent, palette.accent.opacity(0.72)]
                            : [palette.secondaryText.opacity(0.35), palette.secondaryText.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: "globe")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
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
                .frame(height: 54)
                .frame(maxWidth: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.cardStroke, lineWidth: 0.5)
                }
        }
    }

    private func miniPhonePreview(tokens: BrowserColorTokens) -> some View {
        VStack(spacing: 4) {
            Spacer(minLength: 4)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(tokens.accent.opacity(0.24))
                .frame(height: 12)
                .padding(.horizontal, 6)
            Spacer(minLength: 2)
            HStack(spacing: 3) {
                Circle().fill(tokens.controlFill).frame(width: 8, height: 8)
                Capsule().fill(tokens.controlFill).frame(height: 9)
                Circle().fill(tokens.controlFill).frame(width: 8, height: 8)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(tokens.chrome, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
        ZStack {
            if style == .solid {
                colorScheme == .dark ? Color.black : Color.white
            } else {
                LinearGradient(
                    colors: colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if style != .solid {
                Circle()
                    .fill(.white.opacity(0.32))
                    .frame(width: 24, height: 24)
                    .blur(radius: 6)
                    .offset(x: -8, y: -9)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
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
            // Visual sample preview so users immediately see shape, size and spacing
            // changes even before pinning their first favorite.
            HStack(spacing: spacing) {
                ForEach(Self.sampleTiles, id: \.0) { letter, hex in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: cornerRadius ?? (iconSize / 2), style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(velaHex: hex).opacity(0.85), Color(velaHex: hex)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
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

private struct PaletteCharacterSwatch: View {
    var palette: BrowserPalette

    var body: some View {
        let style = palette.visualStyle
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.light.accent.opacity(0.24), palette.light.accent.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Circle()
                .fill(palette.light.accent)
                .frame(width: 22, height: 22)
                .overlay {
                    Image(systemName: style.icons == .filled ? "sparkle" : "circle.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .shadow(color: palette.light.accent.opacity(0.38), radius: 5, y: 2)
        }
        .frame(width: 44, height: 44)
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.light.accent.opacity(0.28), lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}
