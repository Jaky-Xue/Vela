//
//  AboutView.swift
//  Vela
//
//  Visual About screen featuring app hero card, live GitHub Releases version
//  detection & update download flow, onboarding replay, and compact license tiles.
//

import SwiftUI
import UIKit

// MARK: - About

struct AboutView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.openURL) private var openURL

    @State private var updater = AppUpdateService()
    @State private var showsWelcome = false
    @State private var showsReleaseNotes = false

    private static let marketingVersion = Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString"
    ) as? String ?? "?"

    private static let buildVersion = Bundle.main.object(
        forInfoDictionaryKey: "CFBundleVersion"
    ) as? String ?? "?"

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: App Hero & Live Version Status
            Section {
                VStack(spacing: 14) {
                    Image("AppLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 82, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                        }
                        .shadow(color: palette.accent.opacity(0.24), radius: 16, y: 8)

                    VStack(spacing: 6) {
                        Text("Vela")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(palette.primaryText)

                        HStack(spacing: 8) {
                            SettingsStatusCapsule(
                                text: "v\(updater.currentVersion)",
                                color: palette.accent
                            )
                            versionStatusBadge
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(palette.cardStroke, lineWidth: 0.75)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            // MARK: Version Check & Update Card
            Section {
                updateActionCard
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                Text("版本更新")
            }

            // MARK: Visual Quick Shortcut Tiles
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsActionTile(
                        title: "使用指南",
                        subtitle: "重温动画引导",
                        symbol: "sparkles",
                        topHex: 0x8B5CF6,
                        bottomHex: 0x6D28D9
                    ) {
                        showsWelcome = true
                    }

                    SettingsActionTile(
                        title: "GitHub 主页",
                        subtitle: "源码与发布页",
                        symbol: "chevron.left.forwardslash.chevron.right",
                        topHex: 0x334155,
                        bottomHex: 0x0F172A
                    ) {
                        openURLInBrowser(AppUpdateService.repositoryURL)
                    }

                    SettingsActionTile(
                        title: "开源协议",
                        subtitle: "GPL-3.0",
                        symbol: "doc.text.fill",
                        topHex: 0x0EA5E9,
                        bottomHex: 0x0284C7
                    ) {
                        openURLInBrowser(URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                    }

                    SettingsActionTile(
                        title: "发布记录",
                        subtitle: "历史版本",
                        symbol: "tag.fill",
                        topHex: 0x10B981,
                        bottomHex: 0x059669
                    ) {
                        openURLInBrowser(AppUpdateService.releasesPageURL)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("探索与协议")
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .sheet(isPresented: $showsWelcome) {
            BrowserWelcomeView(layout: env.settings.interfaceLayout) { showsWelcome = false }
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showsReleaseNotes) {
            if case let .updateAvailable(release) = updater.state {
                ReleaseNotesSheet(release: release) {
                    showsReleaseNotes = false
                    openURLInBrowser(release.primaryDownloadURL)
                } onOpenReleasePage: {
                    showsReleaseNotes = false
                    openURLInBrowser(release.releasePageURL)
                }
                .browserAmbientSheet()
            }
        }
    }

    // MARK: - Update UI

    @ViewBuilder
    private var versionStatusBadge: some View {
        switch updater.state {
        case .idle:
            SettingsStatusCapsule(
                text: "Build \(Self.buildVersion)",
                color: palette.secondaryText
            )
        case .checking:
            SettingsStatusCapsule(
                text: "检测中…",
                color: Color(velaHex: 0x2563EB)
            )
        case .upToDate:
            SettingsStatusCapsule(
                text: "已是最新",
                color: Color(velaHex: 0x16A34A),
                symbol: "checkmark.circle.fill"
            )
        case let .updateAvailable(release):
            SettingsStatusCapsule(
                text: "新版 v\(release.version)",
                color: Color(velaHex: 0xEA580C),
                symbol: "arrow.up.circle.fill"
            )
        case .failed:
            SettingsStatusCapsule(
                text: "检测失败",
                color: Color(velaHex: 0xDC2626),
                symbol: "exclamationmark.triangle.fill"
            )
        }
    }

    @ViewBuilder
    private var updateActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch updater.state {
            case .idle:
                SettingsSolidButton(
                    title: "检查新版本",
                    symbol: "arrow.triangle.2.circlepath",
                    tone: .accent
                ) {
                    Task { await updater.checkForUpdates() }
                }

            case .checking:
                SettingsSolidButton(
                    title: "正在检查更新…",
                    tone: .accent,
                    isLoading: true
                ) {}

            case let .upToDate(_, checkedAt):
                HStack(spacing: 10) {
                    VibrantIconBadge(
                        symbolName: "checkmark.seal.fill",
                        topHex: 0x22C55E,
                        bottomHex: 0x16A34A,
                        size: 38,
                        symbolSize: 18,
                        cornerRadius: 11
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前已是最新版本")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("检测时间 \(checkedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color(velaHex: 0x16A34A).opacity(0.35), lineWidth: 1)
                }

                SettingsSolidButton(
                    title: "重新检测",
                    symbol: "arrow.clockwise",
                    tone: .secondary,
                    compact: true
                ) {
                    Task { await updater.checkForUpdates() }
                }

            case let .updateAvailable(release):
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        VibrantIconBadge(
                            symbolName: "arrow.down.app.fill",
                            topHex: 0x3B82F6,
                            bottomHex: 0x2563EB,
                            size: 42,
                            symbolSize: 20,
                            cornerRadius: 12
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("发现新版本 v\(release.version)")
                                    .font(.headline)
                                    .foregroundStyle(palette.primaryText)
                                if let size = release.formattedAssetSize {
                                    SettingsStatusCapsule(text: size, color: palette.accent)
                                }
                            }
                            if let date = release.publishedAt {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryText)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if !release.notes.isEmpty {
                        Text(release.notes)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(3)
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: release.ipaDownloadURL != nil ? "下载新版 IPA" : "前往更新",
                            symbol: "arrow.down.circle.fill",
                            tone: .success,
                            compact: true
                        ) {
                            openURLInBrowser(release.primaryDownloadURL)
                        }

                        SettingsSolidButton(
                            title: "更新详情",
                            symbol: "doc.plaintext",
                            tone: .solid(topHex: 0x3B82F6, bottomHex: 0x2563EB),
                            compact: true
                        ) {
                            showsReleaseNotes = true
                        }
                    }
                }
                .padding(14)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1.2)
                }

            case let .failed(message):
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        VibrantIconBadge(
                            symbolName: "wifi.exclamationmark",
                            topHex: 0xEF4444,
                            bottomHex: 0xDC2626,
                            size: 36,
                            symbolSize: 16,
                            cornerRadius: 10
                        )
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(palette.primaryText)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(
                        Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )

                    SettingsSolidButton(
                        title: "重试检查更新",
                        symbol: "arrow.clockwise",
                        tone: .accent,
                        compact: true
                    ) {
                        Task { await updater.checkForUpdates() }
                    }
                }
            }
        }
    }

    private func openURLInBrowser(_ url: URL) {
        openURL(url)
    }
}

// MARK: - Release Notes Sheet

private struct ReleaseNotesSheet: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    var release: AppReleaseInfo
    var onDownload: () -> Void
    var onOpenReleasePage: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        VibrantIconBadge(
                            symbolName: "sparkles",
                            topHex: 0x3B82F6,
                            bottomHex: 0x1D4ED8,
                            size: 46,
                            symbolSize: 20,
                            cornerRadius: 13
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(release.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(palette.primaryText)
                            HStack(spacing: 6) {
                                SettingsStatusCapsule(text: release.tagName, color: palette.accent)
                                if let size = release.formattedAssetSize {
                                    SettingsStatusCapsule(text: size, color: Color(velaHex: 0x16A34A))
                                }
                            }
                        }
                    }

                    if !release.notes.isEmpty {
                        Text(release.notes)
                            .font(.subheadline)
                            .foregroundStyle(palette.primaryText)
                            .lineSpacing(4)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                    }

                    VStack(spacing: 10) {
                        SettingsSolidButton(
                            title: release.ipaDownloadURL != nil ? "下载新版 IPA" : "前往下载",
                            symbol: "arrow.down.circle.fill",
                            tone: .success,
                            action: onDownload
                        )

                        SettingsSolidButton(
                            title: "在 GitHub 查看发布页",
                            symbol: "safari",
                            tone: .secondary,
                            compact: true,
                            action: onOpenReleasePage
                        )
                    }
                }
                .padding(20)
            }
            .navigationTitle("更新详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
