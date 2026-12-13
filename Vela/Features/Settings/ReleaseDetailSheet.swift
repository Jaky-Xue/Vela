//
//  ReleaseDetailSheet.swift
//  Vela
//
//  Refined Apple-craft Release Detail Sheet:
//  - Atmospheric gradient hero banner with elevated AppLogo, version upgrade
//    pill (`vCurrent -> vLatest`), release date and package size chips.
//  - Structured, icon-categorized changelog cards with rich inline Markdown
//    rendering instead of raw text dumps.
//  - Dedicated package & SHA-256 checksum card with 1-tap copy.
//  - Sticky frosted glass action bar for instant IPA download & GitHub view.
//

import SwiftUI
import UIKit

struct ReleaseDetailSheet: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var release: AppReleaseInfo
    var currentVersion: String
    var isNewerVersion: Bool = true
    var onDownload: () -> Void
    var onOpenReleasePage: () -> Void

    @State private var copiedChecksum = false
    @State private var toastMessage: String?

    private var document: ReleaseNotesDocument {
        ReleaseNotesParser.parse(release.notes)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroHeaderCard

                    if !document.highlights.isEmpty {
                        highlightsSection
                    }

                    if !document.paragraphs.isEmpty {
                        paragraphsCard
                    }

                    if document.isEmpty {
                        emptyNotesCard
                    }

                    packageVerificationCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background {
                ZStack {
                    AmbientBackgroundView()
                    (colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.42))
                        .ignoresSafeArea()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                stickyActionBar
            }
            .navigationTitle(isNewerVersion ? "发现新版本" : "版本详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: release.releasePageURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .accessibilityLabel("分享发布页链接")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .browserToast($toastMessage)
    }

    // MARK: - Hero Header Card

    private var heroHeaderCard: some View {
        let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return ZStack {
            // Soft luminous ambient wash anchored to the active theme palette
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        palette.accent.opacity(0.26),
                        palette.card.opacity(0.95),
                        palette.card
                    ]
                    : [
                        palette.accent.opacity(0.14),
                        palette.card.opacity(0.96),
                        palette.card
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    palette.accent.opacity(colorScheme == .dark ? 0.30 : 0.16),
                    .clear
                ],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 210
            )

            VStack(spacing: 14) {
                ZStack(alignment: .topTrailing) {
                    Image("AppLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 78, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [.white.opacity(0.55), .white.opacity(0.08)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1
                                )
                        }
                        .shadow(
                            color: palette.accent.opacity(colorScheme == .dark ? 0.36 : 0.22),
                            radius: 16,
                            y: 8
                        )

                    Text(isNewerVersion ? "NEW" : "最新")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(palette.accent, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(palette.card, lineWidth: 1.5)
                        }
                        .offset(x: 10, y: -6)
                }

                VStack(spacing: 5) {
                    Text(document.headline ?? release.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(palette.primaryText)
                        .multilineTextAlignment(.center)

                    versionProgressionPill
                }

                // Compact metadata chips row
                HStack(spacing: 8) {
                    metadataChip(symbol: "tag.fill", text: release.tagName, tint: palette.accent)

                    if let size = release.formattedAssetSize {
                        metadataChip(symbol: "shippingbox.fill", text: size, tint: Color(uiColor: .systemGreen))
                    }

                    if let publishedAt = release.publishedAt {
                        metadataChip(
                            symbol: "calendar",
                            text: publishedAt.formatted(date: .abbreviated, time: .omitted),
                            tint: palette.secondaryText
                        )
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
        .clipShape(cardShape)
        .overlay {
            cardShape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            palette.accent.opacity(colorScheme == .dark ? 0.42 : 0.26),
                            palette.cardStroke
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07),
            radius: 18,
            y: 8
        )
    }

    private var versionProgressionPill: some View {
        HStack(spacing: 6) {
            if isNewerVersion && !currentVersion.isEmpty {
                Text("v\(currentVersion)")
                    .foregroundStyle(palette.secondaryText)
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.accent)
                Text("v\(release.version)")
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .systemGreen))
                Text("当前已安装 v\(release.version)")
                    .fontWeight(.medium)
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .font(.footnote.monospacedDigit())
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(palette.controlFill.opacity(colorScheme == .dark ? 0.9 : 0.85), in: Capsule())
    }

    private func metadataChip(symbol: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.caption2.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(palette.primaryText.opacity(0.86))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            palette.surface.opacity(colorScheme == .dark ? 0.55 : 0.78),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(palette.cardStroke, lineWidth: 0.5)
        }
    }

    // MARK: - Categorized Highlights Section

    private var highlightsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.accent)
                Text("更新亮点")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Text("\(document.highlights.count) 项改进")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.secondaryText.opacity(0.85))
            }
            .padding(.horizontal, 6)

            VStack(spacing: 10) {
                ForEach(document.highlights) { item in
                    highlightCard(item)
                }
            }
        }
    }

    private func highlightCard(_ item: ReleaseHighlight) -> some View {
        let tint = categoryColor(item.category)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(alignment: .top, spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(colorScheme == .dark ? 0.28 : 0.16),
                                tint.opacity(colorScheme == .dark ? 0.16 : 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: item.category.symbolName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 36, height: 36)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)

                if !item.detail.isEmpty {
                    markdownText(item.detail)
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(palette.card.opacity(colorScheme == .dark ? 0.92 : 0.96), in: shape)
        .overlay {
            shape.strokeBorder(palette.cardStroke, lineWidth: 0.6)
        }
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.16 : 0.04),
            radius: 10,
            y: 4
        )
    }

    private var paragraphsCard: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(document.paragraphs.enumerated()), id: \.offset) { _, text in
                markdownText(text)
                    .font(.subheadline)
                    .foregroundStyle(palette.primaryText)
                    .lineSpacing(4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card.opacity(colorScheme == .dark ? 0.92 : 0.96), in: shape)
        .overlay {
            shape.strokeBorder(palette.cardStroke, lineWidth: 0.6)
        }
    }

    private var emptyNotesCard: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: "doc.plaintext")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            Text("此版本包含体验优化与稳定性修复，点击下方按钮即可获取最新版安装包。")
                .font(.footnote)
                .foregroundStyle(palette.secondaryText)
                .lineSpacing(3)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card.opacity(colorScheme == .dark ? 0.92 : 0.96), in: shape)
        .overlay {
            shape.strokeBorder(palette.cardStroke, lineWidth: 0.6)
        }
    }

    // MARK: - Package & Checksum Verification Card

    private var packageVerificationCard: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .systemGreen))
                Text("安装包与校验信息")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                if let assetName = release.ipaAssetName {
                    Text(assetName)
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }

            if let buildSummary = document.buildSummary {
                Text(buildSummary)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .lineSpacing(3)
            }

            if let sha = document.sha256 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("SHA-256")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = sha
                            BrowserHaptics.selection()
                            withAnimation(BrowserMotion.hint(reduceMotion)) {
                                copiedChecksum = true
                            }
                            toastMessage = "已复制 SHA-256 校验值"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                withAnimation(BrowserMotion.hint(reduceMotion)) {
                                    copiedChecksum = false
                                }
                            }
                        } label: {
                            Label(copiedChecksum ? "已复制" : "复制校验值", systemImage: copiedChecksum ? "checkmark" : "doc.on.doc")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedChecksum ? Color(uiColor: .systemGreen) : palette.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(sha)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.primaryText.opacity(0.84))
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card.opacity(colorScheme == .dark ? 0.90 : 0.94), in: shape)
        .overlay {
            shape.strokeBorder(palette.cardStroke, lineWidth: 0.6)
        }
    }

    // MARK: - Sticky Frosted Footer Action Bar

    private var stickyActionBar: some View {
        VStack(spacing: 10) {
            Button {
                BrowserHaptics.lightImpact()
                onDownload()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                    Text(downloadButtonTitle)
                        .font(.system(size: 16, weight: .semibold))
                    if let size = release.formattedAssetSize {
                        Text("· \(size)")
                            .font(.footnote.weight(.medium))
                            .opacity(0.86)
                    }
                }
                .foregroundStyle(palette.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    LinearGradient(
                        colors: [palette.accent, palette.accent.opacity(0.86)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                }
                .shadow(
                    color: palette.accent.opacity(colorScheme == .dark ? 0.36 : 0.24),
                    radius: 12,
                    y: 5
                )
            }
            .buttonStyle(SettingsPressButtonStyle())

            Button {
                BrowserHaptics.selection()
                onOpenReleasePage()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "safari")
                        .font(.system(size: 13, weight: .medium))
                    Text("在 GitHub 查看完整发布页")
                        .font(.footnote.weight(.medium))
                }
                .foregroundStyle(palette.secondaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.separator.opacity(0.6))
                .frame(height: 0.5)
        }
    }

    private var downloadButtonTitle: String {
        if release.ipaDownloadURL != nil {
            return isNewerVersion ? "下载新版 IPA" : "下载此版本 IPA"
        }
        return "前往下载页面"
    }

    private func categoryColor(_ category: ReleaseHighlight.Category) -> Color {
        switch category {
        case .downloads: return Color(uiColor: .systemBlue)
        case .tabs: return Color(uiColor: .systemIndigo)
        case .appearance: return Color(uiColor: .systemPurple)
        case .bookmarks: return Color(uiColor: .systemOrange)
        case .network: return Color(uiColor: .systemTeal)
        case .performance: return Color(uiColor: .systemGreen)
        case .testing: return Color(uiColor: .systemMint)
        case .general: return palette.accent
        }
    }

    private func markdownText(_ source: String) -> Text {
        if let parsed = try? AttributedString(
            markdown: source,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(parsed)
        }
        return Text(source)
    }
}
