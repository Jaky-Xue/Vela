//
//  SettingsView.swift
//  Vela
//
//  Native iOS-style grouped settings index with system search bar, account
//  header card, shadowless squircle icons, and clean trailing status labels.
//

import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let marketingVersion = Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString"
    ) as? String ?? ""

    /// A page to open above the root. Any context that names a specific
    /// screen pushes it directly instead of landing the user on a list of
    /// nouns to hunt through.
    @State private var pushedDestination: SettingsDestination?
    /// What the search field holds. Empty means the whole map.
    @State private var searchText = ""
    @ScaledMetric(relativeTo: .body) private var accountAvatarSize: CGFloat = 54

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(initialDestination: SettingsDestination? = nil) {
        _pushedDestination = State(initialValue: initialDestination)
    }

    var body: some View {
        let _ = env.settings.appLanguage
        List {
            if showsAccountSection {
                Section {
                    NavigationLink {
                        LoginSettingsView()
                    } label: {
                        accountModuleCard
                    }
                }
            }

            ForEach(visibleSections) { section in
                Section {
                    ForEach(section.rows) { row in
                        NavigationLink {
                            row.destination.view
                        } label: {
                            settingsRow(row, sectionTitle: section.title)
                        }
                    }
                } header: {
                    if !section.title.isEmpty {
                        Text(section.title)
                            .font(.footnote.weight(.medium))
                            .textCase(nil)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                }
            }

            if !showsAccountSection && visibleSections.isEmpty {
                Section {
                    ContentUnavailableView.search(text: searchText)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .settingsList()
        .scrollDismissesKeyboard(.immediately)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索设置"
        )
        .task {
            await env.services.webAccounts.refreshSessions()
        }
        .navigationDestination(item: $pushedDestination) { destination in
            destination.view
        }
        // The appearance is applied to the window and to the presented view
        // controllers (`AppearanceMode.applyToAllWindows`), so this sheet —
        // including the Appearance screen pushed from it — re-resolves its
        // colours without a per-sheet preference pin.
        .navigationTitle(
            String(localized: "设置", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        )
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
    }

    // MARK: - Account module

    private var signedInProviders: [WebAccountProvider] {
        WebAccountProvider.allCases.filter { env.services.webAccounts.session(for: $0) == .signedIn }
    }

    private var savedAccounts: [WebAccount] {
        WebAccountProvider.allCases.flatMap { env.services.webAccounts.accounts(for: $0) }
    }

    private var showsAccountSection: Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return SettingsDestination.login.title.localizedCaseInsensitiveContains(query)
            || SettingsDestination.login.searchKeywords.localizedCaseInsensitiveContains(query)
            || accountTitle.localizedCaseInsensitiveContains(query)
            || accountSubtitle.localizedCaseInsensitiveContains(query)
    }

    private var accountTitle: String {
        if let first = savedAccounts.first {
            if !first.label.isEmpty { return first.label }
            return maskedAddress(first.email)
        }
        return signedInProviders.isEmpty ? String(localized: "用户登录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "已登录账号", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    }

    private var accountSubtitle: String {
        let signed = signedInProviders.map(\.displayName)
        if signed.count == WebAccountProvider.allCases.count {
            return String(localized: "Google · Apple 已登录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        if signed.count == 1 {
            return String(localized: "\(signed[0]) 已登录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        if !savedAccounts.isEmpty {
            return String(localized: "\(savedAccounts.count) 个本机账号", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        return "Google · Apple"
    }

    private func maskedAddress(_ email: String) -> String {
        let parts = email.split(separator: "@", maxSplits: 1)
        guard parts.count == 2, let head = parts[0].first else { return "•••" }
        return "\(head)•••@\(parts[1])"
    }

    private var accountModuleCard: some View {
        let highlightedTitle = OmniboxTextHighlighter.highlighted(
            accountTitle,
            query: searchText,
            accent: palette.accent,
            base: palette.primaryText,
            font: BrowserTypography.headline,
            highlight: palette.matchHighlight
        )
        return HStack(spacing: 14) {
            UserAvatarView(
                isSignedIn: !signedInProviders.isEmpty,
                size: min(accountAvatarSize, 62),
                showsOnlineBadge: false
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(highlightedTitle)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                Text(accountSubtitle)
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - The map

    /// Every row, in the order the root shows them. The details are the values
    /// in force and are read from the environment at body time.
    private var allSections: [SettingsSectionSpec] {
        let adBlockOn = env.settings.contentBlocker.enabled
        let scriptsOn = env.settings.preferences.userScriptsEnabled
        let enabledScriptCount = env.userScripts.scripts.filter(\.enabled).count
        let scriptDetail: String = {
            guard scriptsOn else { return String(localized: "已关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) }
            return enabledScriptCount > 0 ? String(localized: "\(enabledScriptCount) 个启用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "已开启", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }()
        let hiddenRuleCount = env.settings.manualElementHide.sites.reduce(0) { $0 + $1.rules.count }
        let sitePermissionCount = env.settings.preferences.sitePermissionRules?.count ?? 0
        let privateOn = env.settings.preferences.privateBrowsingMode ?? false
        let trackingLevel = env.settings.preferences.webSecurity.trackingProtection
        let webrtcOn = env.settings.webRTCProtectionEnabled
        let proxyOn = env.proxy.proxySettings.isEffectivelyEnabled
        let syncOn = env.webdavSync.syncSettings.enabled

        return [
            SettingsSectionSpec(title: String(localized: "常规与外观", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), rows: [
                SettingsRowSpec(
                    destination: .general,
                    detail: env.settings.interfaceLayout == .automatic ? "" : env.settings.interfaceLayout.displayName
                ),
                SettingsRowSpec(destination: .appearance, detail: appearanceSummary),
                SettingsRowSpec(destination: .toolbar),
                SettingsRowSpec(
                    destination: .menuPanel,
                    detail: String(localized: "\(env.settings.menuLayout.visibleTiles.count) 项", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                )
            ]),
            SettingsSectionSpec(title: String(localized: "浏览与内容", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), rows: [
                SettingsRowSpec(destination: .searchEngine, detail: env.settings.preferences.searchEngine.activeEngine.name),
                SettingsRowSpec(destination: .userAgent, detail: userAgentSummary),
                SettingsRowSpec(
                    destination: .contentBlocker,
                    detail: adBlockOn ? String(localized: "已开启", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "已关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    statusColor: adBlockOn ? Color(uiColor: .systemGreen) : nil
                ),
                SettingsRowSpec(
                    destination: .elementHide,
                    detail: hiddenRuleCount > 0 ? String(localized: "\(hiddenRuleCount) 条", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : ""
                ),
                SettingsRowSpec(
                    destination: .userScripts,
                    detail: scriptDetail
                )
            ]),
            SettingsSectionSpec(title: String(localized: "隐私与安全", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), rows: [
                SettingsRowSpec(
                    destination: .privateBrowsing,
                    detail: privateOn ? String(localized: "已开启", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : "",
                    statusColor: privateOn ? Color(velaHex: 0x6E56CF) : nil
                ),
                SettingsRowSpec(
                    destination: .safeBrowsing,
                    detail: trackingLevel.displayName
                ),
                SettingsRowSpec(
                    destination: .sitePermissions,
                    detail: sitePermissionCount > 0 ? String(localized: "\(sitePermissionCount) 项规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : ""
                ),
                SettingsRowSpec(
                    destination: .externalNavigation,
                    detail: env.settings.preferences.externalNavigationDefault.displayName
                ),
                SettingsRowSpec(
                    destination: .webrtc,
                    detail: webrtcOn ? env.settings.webRTCProtectionSelection.displayName : String(localized: "已关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                )
            ]),
            SettingsSectionSpec(title: String(localized: "网络", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), rows: [
                SettingsRowSpec(
                    destination: .secureDns,
                    detail: env.secureDns.statusDetail,
                    statusColor: env.secureDns.isEnabled
                        ? (env.secureDns.lastError == nil ? Color(uiColor: .systemGreen) : Color(uiColor: .systemOrange))
                        : nil
                ),
                SettingsRowSpec(
                    destination: .proxy,
                    detail: env.proxy.statusDetail.isEmpty ? String(localized: "已关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : env.proxy.statusDetail,
                    statusColor: proxyOn ? Color(uiColor: .systemGreen) : nil
                )
            ]),
            SettingsSectionSpec(title: String(localized: "密码与数据", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), rows: [
                SettingsRowSpec(destination: .passwords),
                SettingsRowSpec(destination: .downloads, detail: env.downloads.activeCount > 0
                    ? String(localized: "\(env.downloads.activeCount) 项下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : ""),
                SettingsRowSpec(
                    destination: .dataTransfer,
                    detail: syncOn ? String(localized: "自动同步", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : ""
                ),
                SettingsRowSpec(destination: .clearData)
            ]),
            SettingsSectionSpec(title: "", rows: [
                SettingsRowSpec(
                    destination: .about,
                    detail: Self.marketingVersion.isEmpty ? "" : "v\(Self.marketingVersion)"
                )
            ])
        ]
    }

    /// The sections the search leaves standing. A section disappears with its
    /// last matching row, so the result is the answer rather than a set of
    /// empty headings.
    private var visibleSections: [SettingsSectionSpec] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allSections }
        return allSections.compactMap { section in
            let rows = section.title.localizedCaseInsensitiveContains(query)
                ? section.rows : section.rows.filter { $0.matches(query) }
            return rows.isEmpty ? nil : SettingsSectionSpec(title: section.title, rows: rows)
        }
    }

    private var appearanceDetail: String {
        BrowserPalette.all.first { $0.id == env.settings.preferences.themePaletteId }?.displayName
            ?? BrowserPalette.default.displayName
    }

    private var appearanceSummary: String {
        let modeText: String
        switch env.settings.appearanceMode {
        case .system: modeText = String(localized: "自动", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .light: modeText = String(localized: "浅色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dark: modeText = String(localized: "深色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        return "\(modeText) · \(appearanceDetail)"
    }

    private var userAgentSummary: String {
        let stored = env.settings.preferences.customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stored.isEmpty else { return String(localized: "自动", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) }
        if let preset = BrowserUserAgentPreset.matching(stored) {
            return preset.title
        }
        return String(localized: "自定义", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    }

    private func settingsRow(_ row: SettingsRowSpec, sectionTitle: String) -> some View {
        let highlightedTitle = OmniboxTextHighlighter.highlighted(
            row.title,
            query: searchText,
            accent: palette.accent,
            base: palette.primaryText,
            font: BrowserTypography.body,
            highlight: palette.matchHighlight
        )
        return HStack(spacing: 12) {
            SettingsRowIcon(destination: row.destination, filled: true)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(highlightedTitle)
                        .foregroundStyle(palette.primaryText)
                    if isSearching && !sectionTitle.isEmpty {
                        Text(sectionTitle)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                    if !row.detail.isEmpty {
                        HStack(spacing: 5) {
                            if let dotColor = row.statusColor {
                                SettingsStatusDot(color: dotColor)
                            }
                            Text(row.detail)
                                .font(.footnote)
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(highlightedTitle)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)

                    if isSearching && !sectionTitle.isEmpty {
                        Text(sectionTitle)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if row.destination == .searchEngine {
                    HStack(spacing: 6) {
                        SearchEngineIconView(
                            engine: env.settings.preferences.searchEngine.activeEngine,
                            size: 18
                        )
                        Text(row.detail)
                            .font(.subheadline)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(1)
                    }
                } else if !row.detail.isEmpty {
                    HStack(spacing: 6) {
                        if let dotColor = row.statusColor {
                            SettingsStatusDot(color: dotColor)
                        }
                        Text(row.detail)
                            .font(.subheadline)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(1)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Search models

/// One row of the settings map: the destination the row opens, and the value
/// the row states for it. The name, symbol, colour and search words all come
/// from the destination, so a row cannot drift away from its screen.
private struct SettingsRowSpec: Identifiable {
    var destination: SettingsDestination
    var detail: String = ""
    var statusColor: Color? = nil

    var id: String { destination.rawValue }
    var title: String { destination.title }

    func matches(_ query: String) -> Bool {
        title.localizedCaseInsensitiveContains(query)
            || destination.searchKeywords.localizedCaseInsensitiveContains(query)
    }
}

private struct SettingsSectionSpec: Identifiable {
    var title: String
    var rows: [SettingsRowSpec]

    var id: String { title }
}

// MARK: - Deep links

/// A settings screen a context can ask for by name.
///
/// The settings sheet is one NavigationStack; a context that says "网页标识"
/// should land on that screen rather than on the root. Every case here has a
/// row in `SettingsView`, so a deep link and the list cannot describe
/// different screens.
enum SettingsDestination: String, Identifiable, Hashable, CaseIterable {
    case login
    case general
    case appearance
    case toolbar
    case menuPanel
    case downloads
    case searchEngine
    case userAgent
    case userScripts
    case contentBlocker
    case elementHide
    case passwords
    case privateBrowsing
    case safeBrowsing
    case secureDns
    case sitePermissions
    case externalNavigation
    case webrtc
    case proxy
    case clearData
    case dataTransfer
    case about

    var id: String { rawValue }

    @MainActor
    @ViewBuilder
    var view: some View {
        switch self {
        case .login: LoginSettingsView()
        case .general: GeneralSettingsView()
        case .appearance: AppearanceSettingsView()
        case .toolbar: ToolbarSettingsView()
        case .menuPanel: MenuSettingsView()
        case .downloads: DownloadSettingsView()
        case .searchEngine: SearchEngineSettingsView()
        case .userAgent: UserAgentSettingsView()
        case .userScripts: UserScriptsView()
        case .contentBlocker: ContentBlockerSettingsView()
        case .elementHide: ElementHideSettingsView()
        case .passwords: PasswordVaultView()
        case .privateBrowsing: PrivateBrowsingSettingsView()
        case .safeBrowsing: SafeBrowsingSettingsView()
        case .secureDns: SecureDnsSettingsView()
        case .sitePermissions: SitePermissionsSettingsView()
        case .externalNavigation: ExternalNavigationSettingsView()
        case .webrtc: WebRTCProtectionSettingsView()
        case .proxy: ProxySettingsView()
        case .clearData: ClearDataView()
        case .dataTransfer: DataTransferSettingsView()
        case .about: AboutView()
        }
    }
}
