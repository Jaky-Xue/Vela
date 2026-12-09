//
//  AboutView.swift
//  Vela
//
//  Native iOS About screen featuring a clean app hero, live GitHub Releases
//  version update check with flat layered iOS buttons, and borderless shortcut tiles.
//

import SwiftUI
import UIKit

// MARK: - About

extension Notification.Name {
    static let velaDismissSettingsSheet = Notification.Name("org.vela.browser.dismiss-settings-sheet")
}

struct AboutView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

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
            // MARK: App Hero
            Section {
                VStack(spacing: 12) {
                    Image("AppLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 10, y: 4)

                    VStack(spacing: 4) {
                        Text("Vela")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(palette.primaryText)

                        Text("版本 \(updater.currentVersion) (\(Self.buildVersion))")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }

                    versionStatusBadge
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            // MARK: Version Check & Update Card
            Section {
                updateActionCard
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                Text("版本更新")
            }

            // MARK: Explore & License
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsActionTile(
                        title: "使用指南",
                        subtitle: "重温功能引导",
                        symbol: "book.pages.fill",
                        tint: Color(uiColor: .systemIndigo)
                    ) {
                        showsWelcome = true
                    }

                    SettingsActionTile(
                        title: "GitHub 主页",
                        subtitle: "源码与发布页",
                        symbol: "chevron.left.forwardslash.chevron.right",
                        tint: palette.primaryText
                    ) {
                        openURLInBrowser(AppUpdateService.repositoryURL)
                    }

                    SettingsActionTile(
                        title: "开源协议",
                        subtitle: "GPL-3.0",
                        symbol: "doc.text.fill",
                        tint: Color(uiColor: .systemBlue)
                    ) {
                        openURLInBrowser(URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                    }

                    SettingsActionTile(
                        title: "发布记录",
                        subtitle: "历史版本",
                        symbol: "tag.fill",
                        tint: Color(uiColor: .systemGreen)
                    ) {
                        openURLInBrowser(AppUpdateService.releasesPageURL)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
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
            EmptyView()
        case .checking:
            SettingsStatusCapsule(
                text: "正在检查更新…",
                color: palette.accent
            )
        case .upToDate:
            SettingsStatusCapsule(
                text: "已是最新版本",
                color: Color(uiColor: .systemGreen),
                symbol: "checkmark.circle.fill"
            )
        case let .updateAvailable(release):
            SettingsStatusCapsule(
                text: "发现新版 v\(release.version)",
                color: Color(uiColor: .systemOrange),
                symbol: "arrow.up.circle.fill"
            )
        case .failed:
            SettingsStatusCapsule(
                text: "检查失败",
                color: Color(uiColor: .systemRed),
                symbol: "exclamationmark.triangle.fill"
            )
        }
    }

    @ViewBuilder
    private var updateActionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                HStack(spacing: 12) {
                    statusIconCircle(symbol: "checkmark", color: Color(uiColor: .systemGreen))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前已是最新版本")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("检测时间 \(checkedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )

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
                    HStack(spacing: 12) {
                        statusIconCircle(symbol: "arrow.down.app.fill", color: palette.accent)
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
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if !release.notes.isEmpty {
                        Text(release.notes)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(3)
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: release.ipaDownloadURL != nil ? "下载新版 IPA" : "前往更新",
                            symbol: "arrow.down.circle.fill",
                            tone: .accent,
                            compact: true
                        ) {
                            openURLInBrowser(release.primaryDownloadURL)
                        }

                        SettingsSolidButton(
                            title: "更新详情",
                            symbol: "doc.plaintext",
                            tone: .tinted,
                            compact: true
                        ) {
                            showsReleaseNotes = true
                        }
                    }
                }
                .padding(14)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )

            case let .failed(message):
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        statusIconCircle(symbol: "wifi.exclamationmark", color: Color(uiColor: .systemRed))
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(palette.primaryText)
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(
                        Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )

                    SettingsSolidButton(
                        title: "重试检查更新",
                        symbol: "arrow.clockwise",
                        tone: .tinted,
                        compact: true
                    ) {
                        Task { await updater.checkForUpdates() }
                    }
                }
            }
        }
    }

    private func statusIconCircle(symbol: String, color: Color) -> some View {
        ZStack {
            Circle()
                .fill(color.opacity(colorScheme == .dark ? 0.22 : 0.12))
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: 38, height: 38)
        .accessibilityHidden(true)
    }

    private func openURLInBrowser(_ url: URL) {
        env.tabManager.openTab(url: url, openSource: .user, activate: true)
        NotificationCenter.default.post(name: .velaDismissSettingsSheet, object: nil)
    }
}

// MARK: - Release Notes Sheet

private struct ReleaseNotesSheet: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    var release: AppReleaseInfo
    var onDownload: () -> Void
    var onOpenReleasePage: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(palette.accent.opacity(colorScheme == .dark ? 0.22 : 0.12))
                            Image(systemName: "arrow.down.app.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(release.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(palette.primaryText)
                            HStack(spacing: 6) {
                                SettingsStatusCapsule(text: release.tagName, color: palette.accent)
                                if let size = release.formattedAssetSize {
                                    SettingsStatusCapsule(text: size, color: Color(uiColor: .systemGreen))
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
                            tone: .accent,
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
            .background(Color(uiColor: .systemGroupedBackground))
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
