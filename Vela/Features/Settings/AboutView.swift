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
    @State private var showsOnboardingSetup = false
    @State private var presentedRelease: PresentedRelease?

    private struct PresentedRelease: Identifiable {
        let id = UUID()
        let release: AppReleaseInfo
        let isNewer: Bool
    }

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

            // MARK: Onboarding & Guide
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsActionTile(
                        title: String(localized: "初始设置", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        subtitle: String(localized: "语言、外观与搜索", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "slider.horizontal.3",
                        tint: palette.accent
                    ) {
                        showsOnboardingSetup = true
                    }

                    SettingsActionTile(
                        title: String(localized: "使用指南", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        subtitle: String(localized: "重温功能引导", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "book.pages.fill",
                        tint: Color(uiColor: .systemIndigo)
                    ) {
                        showsWelcome = true
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("上手引导")
            }

            // MARK: Explore & License
            Section {
                VStack(spacing: 10) {
                    SettingsActionTile(
                        title: String(localized: "GitHub 主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        subtitle: String(localized: "源码与发布页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "chevron.left.forwardslash.chevron.right",
                        tint: palette.primaryText
                    ) {
                        openURLInBrowser(AppUpdateService.repositoryURL)
                    }

                    LazyVGrid(columns: twoColumns, spacing: 10) {
                        SettingsActionTile(
                            title: String(localized: "开源协议", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            subtitle: "GPL-3.0",
                            symbol: "doc.text.fill",
                            tint: Color(uiColor: .systemBlue)
                        ) {
                            openURLInBrowser(URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                        }

                        SettingsActionTile(
                            title: String(localized: "发布记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            subtitle: String(localized: "历史版本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "tag.fill",
                            tint: Color(uiColor: .systemGreen)
                        ) {
                            openURLInBrowser(AppUpdateService.releasesPageURL)
                        }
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
        .sheet(isPresented: $showsOnboardingSetup) {
            BrowserOnboardingSetupView { completion in
                showsOnboardingSetup = false
                if completion == .openGestureGuide {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showsWelcome = true
                    }
                }
            }
            .environment(\.locale, env.settings.resolvedLocale)
            .environment(\.layoutDirection, env.settings.appLanguage.resolvedLayoutDirection())
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showsWelcome) {
            BrowserWelcomeView(layout: env.settings.interfaceLayout) { showsWelcome = false }
                .environment(\.locale, env.settings.resolvedLocale)
                .environment(\.layoutDirection, env.settings.appLanguage.resolvedLayoutDirection())
                .interactiveDismissDisabled()
        }
        .sheet(item: $presentedRelease) { item in
            ReleaseDetailSheet(
                release: item.release,
                currentVersion: updater.currentVersion,
                isNewerVersion: item.isNewer,
                onDownload: {
                    presentedRelease = nil
                    openURLInBrowser(item.release.primaryDownloadURL)
                },
                onOpenReleasePage: {
                    presentedRelease = nil
                    openURLInBrowser(item.release.releasePageURL)
                }
            )
            .browserAmbientSheet()
            .presentationSizing(.page)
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
                    title: String(localized: "检查新版本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.triangle.2.circlepath",
                    tone: .accent
                ) {
                    Task { await updater.checkForUpdates() }
                }

            case .checking:
                SettingsSolidButton(
                    title: String(localized: "正在检查更新…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    tone: .accent,
                    isLoading: true
                ) {}

            case let .upToDate(latest, checkedAt):
                VStack(spacing: 10) {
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

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: String(localized: "重新检测", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "arrow.clockwise",
                            tone: .secondary,
                            compact: true
                        ) {
                            Task { await updater.checkForUpdates() }
                        }

                        if let latest {
                            SettingsSolidButton(
                                title: String(localized: "版本详情", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                                symbol: "sparkles",
                                tone: .tinted,
                                compact: true
                            ) {
                                presentedRelease = PresentedRelease(release: latest, isNewer: false)
                            }
                        }
                    }
                }

            case let .updateAvailable(release):
                let parsed = ReleaseNotesParser.parse(release.notes)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.accent, palette.accent.opacity(0.75)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(systemName: "arrow.down.app.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(palette.onAccent)
                        }
                        .frame(width: 42, height: 42)
                        .shadow(color: palette.accent.opacity(0.28), radius: 8, y: 3)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("发现新版本 v\(release.version)")
                                    .font(.headline)
                                    .foregroundStyle(palette.primaryText)
                                if let size = release.formattedAssetSize {
                                    SettingsStatusCapsule(text: size, color: palette.accent)
                                }
                            }
                            HStack(spacing: 6) {
                                Text("v\(updater.currentVersion) → v\(release.version)")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(palette.accent)
                                if let date = release.publishedAt {
                                    Text("· \(date.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption)
                                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if !parsed.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(parsed.highlights.prefix(3)) { item in
                                HStack(spacing: 8) {
                                    Image(systemName: item.category.symbolName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 16)
                                    Text(item.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                    if !item.detail.isEmpty {
                                        Text(item.detail)
                                            .font(.caption)
                                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            palette.controlFill.opacity(colorScheme == .dark ? 0.65 : 0.75),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    } else if !release.notes.isEmpty {
                        Text(release.notes)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(3)
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: release.ipaDownloadURL != nil ? String(localized: "下载新版 IPA", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "前往更新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "arrow.down.circle.fill",
                            tone: .accent,
                            compact: true
                        ) {
                            openURLInBrowser(release.primaryDownloadURL)
                        }

                        SettingsSolidButton(
                            title: String(localized: "更新详情", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "sparkles",
                            tone: .tinted,
                            compact: true
                        ) {
                            presentedRelease = PresentedRelease(release: release, isNewer: true)
                        }
                    }
                }
                .padding(16)
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.accent.opacity(colorScheme == .dark ? 0.14 : 0.08), .clear],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.accent.opacity(colorScheme == .dark ? 0.32 : 0.20), lineWidth: 0.8)
                }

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
                        title: String(localized: "重试检查更新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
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
