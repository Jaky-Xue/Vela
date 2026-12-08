//
//  AppearanceSettingsView.swift
//  Vela
//
//  The palette and background pickers, and the side-by-side appearance preview.
//  Mode options share the same selection geometry as other settings.
//

import SwiftUI
import UIKit
import PhotosUI

// MARK: - Appearance

/// The palette picker, plus the per-app appearance override.
struct AppearanceSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var showPhotoPicker = false
    /// 配色 and 背景 are long lists that push everything below them off the
    /// screen; they stay folded to one row each until asked for. The choice is
    /// remembered, because whoever opened one wants it still open next time.
    @AppStorage("org.vela.browser.appearance-palette-expanded") private var paletteExpanded = false
    @AppStorage("org.vela.browser.appearance-background-expanded") private var backgroundExpanded = false

    /// One folded section's row: its icon badge, name and current choice so
    /// the current setting is readable without opening the list.
    private func foldingLabel(
        _ title: String,
        value: String,
        symbol: String,
        topHex: UInt32,
        bottomHex: UInt32
    ) -> some View {
        HStack(spacing: BrowserSpacing.row) {
            VibrantIconBadge(
                symbolName: symbol,
                topHex: topHex,
                bottomHex: bottomHex,
                size: BrowserControlSize.iconTile,
                symbolSize: BrowserControlSize.tileSymbol,
                cornerRadius: BrowserRadius.chip
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(palette.primaryText)
                Text(value)
                    .font(.footnote)
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }

    private var backgroundImageStamp: Double? {
        env.settings.preferences.backgroundImageStamp
    }

    var body: some View {
        List {
            Section {
                ForEach(AppearanceMode.allCases) { mode in
                    Button {
                        guard mode != env.settings.appearanceMode else { return }
                        env.settings.setAppearanceMode(mode)
                    } label: {
                        OptionCardRow(title: mode.displayName, subtitle: nil,
                                      symbol: mode.symbolName, isSelected: mode == env.settings.appearanceMode)
                    }
                    .buttonStyle(.plain)
                }

                // A preview strip, so the choice can be judged without leaving
                // the screen and flipping the whole app back and forth.
                AppearancePreviewStrip()
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("外观模式")
            }

            Section {
                DisclosureGroup(isExpanded: $paletteExpanded) {
                    ForEach(BrowserPalette.all) { candidate in
                        Button {
                            env.settings.update { $0.themePaletteId = candidate.id }
                        } label: {
                            HStack(spacing: 12) {
                                PaletteCharacterSwatch(palette: candidate)
                                Text(candidate.displayName)
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                if env.settings.preferences.themePaletteId == candidate.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                    }
                } label: {
                    foldingLabel(
                        "配色",
                        value: palette.displayName,
                        symbol: "paintpalette",
                        topHex: 0xC026D3,
                        bottomHex: 0x86198F
                    )
                }
            }

            Section {
                DisclosureGroup(isExpanded: $backgroundExpanded) {
                    if let image = BackgroundImageStore.load(stamp: backgroundImageStamp) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 140)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }

                    Button {
                        showPhotoPicker = true
                    } label: {
                        SettingsActionLabel(
                            title: backgroundImageStamp == nil ? "从相册选择图片" : "更换图片",
                            systemImage: "photo"
                        )
                    }

                    if backgroundImageStamp != nil {
                        Button(role: .destructive) {
                            BackgroundImageStore.clear()
                            env.settings.update { $0.backgroundImageStamp = nil }
                        } label: {
                            SettingsActionLabel(title: "移除图片", systemImage: "trash", isDestructive: true)
                        }
                    }
                    if backgroundImageStamp == nil && env.settings.backgroundStyle != palette.visualStyle.recommendedBackground {
                        Button {
                            env.settings.backgroundStyle = palette.visualStyle.recommendedBackground
                        } label: {
                            HStack {
                                SettingsActionLabel(title: "配套背景", systemImage: "sparkles")
                                Spacer()
                                Text(palette.visualStyle.recommendedBackground.displayName)
                                    .font(.footnote)
                                    .foregroundStyle(palette.secondaryText)
                            }
                        }
                    }
                    ForEach(BrowserBackgroundStyle.allCases) { style in
                        Button {
                            env.settings.backgroundStyle = style
                        } label: {
                            HStack(spacing: 12) {
                                BackgroundStyleSwatch(style: style)
                                Text(style.displayName)
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                if env.settings.backgroundStyle == style {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                    }
                } label: {
                    foldingLabel(
                        "背景",
                        value: backgroundImageStamp != nil
                            ? "自定义图片"
                            : env.settings.backgroundStyle.displayName,
                        symbol: "photo",
                        topHex: 0x0284C7,
                        bottomHex: 0x0369A1
                    )
                }
            }

            Section {
                HomeIconDesignPreview()
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                Toggle("显示图标名称", isOn: Binding(
                    get: { env.settings.preferences.homeTileShowsTitle ?? false },
                    set: { value in
                        env.settings.update { $0.homeTileShowsTitle = value }
                    }
                ))

                HStack {
                    Text("图标大小")
                    Spacer()
                    Text("\(Int(env.settings.preferences.homeTileIconSize ?? 40)) pt")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                }
                Slider(
                    value: Binding(
                        get: { env.settings.preferences.homeTileIconSize ?? 40 },
                        set: { newValue in
                            env.settings.update { $0.homeTileIconSize = newValue }
                        }
                    ),
                    in: 28...64,
                    step: 2
                )
                .tint(palette.accent)

                Picker("形状", selection: Binding(
                    get: { env.settings.preferences.homeTileShape ?? "rounded" },
                    set: { newValue in
                        env.settings.update { $0.homeTileShape = newValue }
                    }
                )) {
                    Text("圆角").tag("rounded")
                    Text("圆形").tag("circle")
                    Text("方角").tag("square")
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("间距")
                    Spacer()
                    Text("\(Int(env.settings.preferences.homeTileSpacing ?? 12)) pt")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                }
                Slider(
                    value: Binding(
                        get: { env.settings.preferences.homeTileSpacing ?? 12 },
                        set: { newValue in
                            env.settings.update { $0.homeTileSpacing = newValue }
                        }
                    ),
                    in: 8...28,
                    step: 2
                )
                .tint(palette.accent)
            } header: {
                Text("主页图标")
            } footer: {
                Text("长按主页收藏，可单独设置名称是否显示。")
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

    /// Writes the picture and records its stamp in one step. The shell reads
    /// the stamp, so the change is live behind the settings sheet.
    private func saveBackgroundImage(_ image: UIImage) {
        guard let stamp = BackgroundImageStore.save(image) else { return }
        env.settings.update { $0.backgroundImageStamp = stamp }
    }
}

// MARK: - Photo picker

/// The system photo picker, bridged.
///
/// `PHPicker` rather than the `Photos` framework: the picker runs out of
/// process, hands over exactly the one image the user chose, and asks for no
/// photo-library permission at all — which is the whole reason the feature
/// can ship as a single button.
struct PhotoLibraryPicker: UIViewControllerRepresentable {
    /// Called on the main actor with the chosen image.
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
            // The load lands off the main actor; the caller is a UIKit view
            // and a settings write, so the hop is made before it is handed on.
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let image = object as? UIImage else { return }
                Task { @MainActor in
                    self.parent.onImage(image)
                }
            }
        }
    }
}

/// Both appearances, side by side, drawn as the command bar actually looks.
///
/// The point is comparison without leaving the screen — and without the
/// ambiguity the previous preview carried: it rendered only the mode the user
/// was *not* in, so picking 深色 swapped the picture to a light one at the
/// moment the app itself went dark, and its layout was a top address bar the
/// real chrome no longer has. So this strip always shows both modes with the
/// same three-group bottom bar the browser draws — history buttons, the
/// omnibox field, the view controls — and marks the one currently in effect,
/// which is the one the user can compare against by looking up.
private struct AppearancePreviewStrip: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    /// The mode the app is actually rendering in: the user's choice, or the
    /// system's when the choice is 跟随系统.
    private var effectiveScheme: ColorScheme {
        switch env.settings.appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return colorScheme
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            AppearancePreviewCard(
                tokens: palette.tokens(for: .light),
                title: "浅色",
                isInEffect: effectiveScheme == .light,
                onSelect: { env.settings.setAppearanceMode(.light) }
            )
            AppearancePreviewCard(
                tokens: palette.tokens(for: .dark),
                title: "深色",
                isInEffect: effectiveScheme == .dark,
                onSelect: { env.settings.setAppearanceMode(.dark) }
            )
        }
    }
}

/// One mode's miniature: the chrome's three groups over the page surface, at
/// the proportions of the real bar.
private struct AppearancePreviewCard: View {
    let tokens: BrowserColorTokens
    let title: String
    let isInEffect: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            card
        }
        .buttonStyle(.plain)
        .accessibilityHint("轻点切换到\(title)外观")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                previewGroup {
                    Image(systemName: "chevron.left")
                    Image(systemName: "chevron.right")
                }

                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.green)
                    Text("vela.example.com")
                        .font(.system(size: 9))
                        .foregroundStyle(tokens.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .frame(height: 22)
                .frame(maxWidth: .infinity)
                .background(tokens.controlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                previewGroup {
                    Image(systemName: "square.on.square")
                    Image(systemName: "ellipsis")
                }
            }
            .padding(6)
            .background(tokens.chrome, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(tokens.primaryText)
                if isInEffect {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(tokens.accent)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tokens.surface, in: RoundedRectangle(cornerRadius: BrowserRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BrowserRadius.card, style: .continuous)
                .strokeBorder(
                    isInEffect ? tokens.accent : tokens.cardStroke,
                    lineWidth: isInEffect ? 1.5 : 0.5
                )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isInEffect ? "\(title)预览，当前生效" : "\(title)预览")
    }

    /// One flanking group of glyphs, as the bar's chevron pair and view pair
    /// are drawn.
    private func previewGroup(@ViewBuilder glyphs: () -> some View) -> some View {
        HStack(spacing: 5) {
            glyphs()
        }
        .font(.system(size: 9, weight: .medium))
        .foregroundStyle(tokens.primaryText)
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(tokens.controlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Background swatch

/// A tiny print of a background style, so the list shows the difference
/// rather than naming it.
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
                    .fill(.white.opacity(0.28))
                    .frame(width: 22, height: 22)
                    .blur(radius: 6)
                    .offset(x: -7, y: -8)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }

    private var colors: [Color] {
        switch style {
        case .nightSky: return [Color(velaHex: 0xDDE7FF), Color(velaHex: 0xCBB9EA), Color(velaHex: 0xA8D5DB)]
        case .pearl: return [Color(velaHex: 0xFFF3DE), Color(velaHex: 0xEBCDDC), Color(velaHex: 0xC9E2DF)]
        case .forest: return [Color(velaHex: 0xDCEBCD), Color(velaHex: 0x92BFA8), Color(velaHex: 0x4D9278)]
        case .desert: return [Color(velaHex: 0xF5DFB4), Color(velaHex: 0xDCB49A), Color(velaHex: 0xB9906D)]
        case .solid:
            return [colorScheme == .dark ? .black : .white]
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

/// The real favourites, drawn with the settings above, so 主页图标 shows the
/// shelf the home will actually draw instead of a picture of one.
///
/// The tiles are the user's own; with no favourites there is nothing honest to
/// draw, so the row says so rather than standing in coloured squares.
private struct HomeIconDesignPreview: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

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
        // Every favourite, not the first four: the row is the home's own first
        // row, and a fifth tile that the home draws has to be in it. How many
        // are shown is the measured column count below, exactly as on the home.
        let favorites = env.homeFavorites.favorites

        if favorites.isEmpty {
            Text("主页还没有收藏。添加收藏后，这里会按当前设置显示图标的实际效果。")
                .font(.footnote)
                .foregroundStyle(palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Fixed-width cells starting at the leading edge, the same
            // geometry the home uses. Four equal-share columns were drawn before, which
            // made the picture's spacing disagree with the shelf's and let a
            // large icon plus a wide spacing overflow the row.
            //
            // The width is measured so the preview drops to the number of
            // tiles that actually fit, exactly as the home does.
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


/// A static miniature of the theme's surface geometry and depth, not only its hue.
private struct PaletteCharacterSwatch: View {
    var palette: BrowserPalette

    var body: some View {
        let style = palette.visualStyle
        let depth = style.resolvedElevation(.card)
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [palette.light.surface, palette.light.accent.opacity(0.25)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: style.cardRadius * 0.35, style: .continuous)
                .fill(palette.light.card.opacity(style.cardOpacity(reduceTransparency: false)))
                .overlay {
                    Image(systemName: style.icons == .filled ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.light.accent)
                }
                .frame(width: 28, height: 25)
                .shadow(color: .black.opacity(depth.opacity), radius: depth.radius * 0.3, y: depth.y * 0.3)
        }
        .frame(width: 48, height: 36)
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.light.cardStroke, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}
