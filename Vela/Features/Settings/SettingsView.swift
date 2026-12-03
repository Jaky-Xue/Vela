//
//  SettingsView.swift
//  Vela
//
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    /// A page to open above the root. Any context that names a specific
    /// screen pushes it directly instead of landing the user on a list of
    /// nouns to hunt through.
    @State private var pushedDestination: SettingsDestination?
    /// What the search field holds. Empty means the whole map.
    @State private var searchText = ""

    init(initialDestination: SettingsDestination? = nil) {
        _pushedDestination = State(initialValue: initialDestination)
    }

    var body: some View {
        List {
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

            if visibleSections.isEmpty {
                Section {
                    ContentUnavailableView.search(text: searchText)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .settingsList()
        .scrollDismissesKeyboard(.immediately)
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

    // MARK: - Search

    /// The field above the list. It stays put while the rows scroll: the
    /// search is how a long list is avoided, so it should not be the first
    /// thing to scroll away.
    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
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
        .background(palette.controlFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 0.5)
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
            SettingsSectionSpec(title: "账户与数据", rows: [
                SettingsRowSpec(destination: .login, detail: loginDetail),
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

    private var loginDetail: String {
        WebAccountProvider.allCases.contains { env.services.webAccounts.session(for: $0) == .signedIn }
            ? "已登录" : ""
    }

    private func settingsRow(_ row: SettingsRowSpec) -> some View {
        HStack(spacing: 12) {
            SettingsRowIcon(
                symbolName: row.destination.symbolName,
                tint: row.destination == .clearData ? .red : palette.accent,
                filled: palette.visualStyle.icons == .filled
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.primaryText)
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
