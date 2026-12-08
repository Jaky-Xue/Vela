//
//  SettingsView.swift
//  Vela
//
//  The settings index uses the shared row hierarchy so titles and current
//  values stay readable together at larger text sizes.

import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A page to open above the root. Any context that names a specific
    /// screen pushes it directly instead of landing the user on a list of
    /// nouns to hunt through.
    @State private var pushedDestination: SettingsDestination?
    /// What the search field holds. Empty means the whole map.
    @State private var searchText = ""
    @ScaledMetric(relativeTo: .body) private var accountAvatarSize: CGFloat = 54

    init(initialDestination: SettingsDestination? = nil) {
        _pushedDestination = State(initialValue: initialDestination)
    }

    var body: some View {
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
                            settingsRow(row)
                        }
                    }
                } header: {
                    if !section.title.isEmpty {
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .textCase(nil)
                            .foregroundStyle(palette.secondaryText)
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
        .task {
            await env.services.webAccounts.refreshSessions()
        }
        // A safe-area inset rather than a sibling above the list: the bar then
        // shares the list's own background instead of stacking a second veil
        // over the sheet, and it stays put while the rows scroll under it.
        .safeAreaInset(edge: .top, spacing: 0) {
            searchField
                .padding(.horizontal, BrowserSpacing.regular)
                .padding(.top, 8)
                .padding(.bottom, 10)
                // Rows scroll under the bar; the fill keeps them from reading
                // through it.
                .background(Color(uiColor: .systemGroupedBackground))
        }
        .navigationDestination(item: $pushedDestination) { destination in
            destination.view
        }
        // The appearance is applied to the window and to the presented view
        // controllers (`AppearanceMode.applyToAllWindows`), so this sheet —
        // including the Appearance screen pushed from it — re-resolves its
        // colours without a per-sheet preference pin.
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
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
        return signedInProviders.isEmpty ? "用户登录" : "已登录账号"
    }

    private var accountSubtitle: String {
        let signed = signedInProviders.map(\.displayName)
        if signed.count == WebAccountProvider.allCases.count {
            return "Google 与 Apple 均已登录"
        }
        if signed.count == 1 {
            return "\(signed[0]) 已登录 · 管理本机账号"
        }
        if !savedAccounts.isEmpty {
            return "已保存 \(savedAccounts.count) 个本机账号 · 点击登录"
        }
        return "登录 Google、Apple 账号，管理本机账号"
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
        return HStack(spacing: BrowserSpacing.regular - 2) {
            UserAvatarView(
                isSignedIn: !signedInProviders.isEmpty,
                size: min(accountAvatarSize, 64)
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(highlightedTitle)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                    if !signedInProviders.isEmpty {
                        Text("在线")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(velaHex: 0x16A34A))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Color(velaHex: 0x22C55E).opacity(0.14),
                                in: Capsule()
                            )
                    }
                }

                Text(accountSubtitle)
                    .font(BrowserTypography.footnote)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Search

    /// The field above the list. It stays put while the rows scroll: the
    /// search is how a long list is avoided, so it should not be the first
    /// thing to scroll away.
    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .accessibilityHidden(true)

            TextField("搜索设置", text: $searchText)
                .textFieldStyle(.plain)
                .font(.body)
                .foregroundStyle(palette.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    // MARK: - The map

    /// Every row, in the order the root shows them. The details are the values
    /// in force and are read from the environment at body time.
    private var allSections: [SettingsSectionSpec] {
        [
            SettingsSectionSpec(title: "浏览器", rows: [
                SettingsRowSpec(destination: .general),
                SettingsRowSpec(destination: .appearance, detail: appearanceDetail),
                SettingsRowSpec(destination: .toolbar),
                SettingsRowSpec(destination: .menuPanel)
            ]),
            SettingsSectionSpec(title: "网页与内容", rows: [
                SettingsRowSpec(destination: .searchEngine, detail: env.settings.preferences.searchEngine.activeEngine.name),
                SettingsRowSpec(destination: .userAgent),
                SettingsRowSpec(destination: .contentBlocker, detail: env.settings.contentBlocker.enabled ? "" : "已关闭"),
                SettingsRowSpec(destination: .elementHide),
                SettingsRowSpec(destination: .userScripts, detail: env.settings.preferences.userScriptsEnabled ? "" : "已关闭")
            ]),
            SettingsSectionSpec(title: "隐私与安全", rows: [
                SettingsRowSpec(destination: .privateBrowsing),
                SettingsRowSpec(destination: .safeBrowsing),
                SettingsRowSpec(destination: .sitePermissions),
                SettingsRowSpec(destination: .externalNavigation),
                SettingsRowSpec(destination: .webrtc)
            ]),
            SettingsSectionSpec(title: "密码与数据", rows: [
                SettingsRowSpec(destination: .passwords),
                SettingsRowSpec(destination: .downloads, detail: env.downloads.activeCount > 0
                    ? "\(env.downloads.activeCount) 项正在下载" : ""),
                SettingsRowSpec(destination: .dataTransfer),
                SettingsRowSpec(destination: .clearData)
            ]),
            SettingsSectionSpec(title: "", rows: [
                SettingsRowSpec(destination: .about)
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

    private func settingsRow(_ row: SettingsRowSpec) -> some View {
        let highlightedTitle = OmniboxTextHighlighter.highlighted(
            row.title, query: searchText, accent: palette.primaryText, base: palette.primaryText,
            font: BrowserTypography.body, highlight: palette.matchHighlight
        )
        return BrowserListRow(title: row.title, subtitle: row.detail, highlightedTitle: highlightedTitle) {
            SettingsRowIcon(
                destination: row.destination,
                filled: true
            )
        } trailing: {
            if row.destination == .searchEngine {
                SearchEngineIconView(
                    engine: env.settings.preferences.searchEngine.activeEngine,
                    size: 22
                )
            }
        }
    }
}

// MARK: - Search models

/// One row of the settings map: the destination the row opens, and the value
/// the row states for it. The name, symbol, colour and search words all come
/// from the destination, so a row cannot drift away from its screen.
private struct SettingsRowSpec: Identifiable {
    var destination: SettingsDestination
    var detail: String = ""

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
    case sitePermissions
    case externalNavigation
    case webrtc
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
        case .sitePermissions: SitePermissionsSettingsView()
        case .externalNavigation: ExternalNavigationSettingsView()
        case .webrtc: WebRTCProtectionSettingsView()
        case .clearData: ClearDataView()
        case .dataTransfer: DataTransferSettingsView()
        case .about: AboutView()
        }
    }
}
