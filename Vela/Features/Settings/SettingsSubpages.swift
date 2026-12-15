//
//  SettingsSubpages.swift
//  Vela
//
//  The settings destinations past the main list: default site permissions,
//  external navigation, downloads, and clearing site data.
//

import SwiftUI
import UIKit
import WebKit

// MARK: - Hidden elements

/// The selectors the element picker added, grouped by site.
///
/// The picker is a direct action — the user pointed at one element and asked
/// for it to go — so its records are kept and managed here rather than folded
/// into a filter-list subscription. Removing a rule takes effect on the next
/// load of that site.
struct ElementHideSettingsView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        List {
            if env.settings.manualElementHide.sites.isEmpty {
                Section {
                    SettingsEmptyStateView(
                        symbol: "eye.slash",
                        title: String(localized: "暂无隐藏规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                    )
                }
            } else {
                ForEach(env.settings.manualElementHide.sites) { site in
                    Section {
                        ForEach(site.rules) { rule in
                            HStack(spacing: 10) {
                                Text(rule.selector)
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(2)
                                Spacer(minLength: 6)
                                Button(role: .destructive) {
                                    env.settings.removeManualElementHide(
                                        ruleId: rule.id,
                                        host: site.host
                                    )
                                    if let tab = env.tabManager.activeTab { env.webCoordinator.applyManualElementHides(to: env.tabManager.webView(for: tab.id), host: site.host) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Color(uiColor: .systemRed))
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除这条隐藏规则")
                            }
                        }
                    } header: {
                        Text(site.host)
                    }
                }
            }
        }
        .navigationTitle("隐藏的元素")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }
}

// MARK: - External navigation

struct ExternalNavigationSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @State private var newHost = ""
    @State private var newPolicy: ExternalNavigationAppOpenPolicy = .ask
    @State private var confirmClearingAudit = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    ForEach(ExternalNavigationAppOpenPolicy.allCases) { policy in
                        let colors = policyColors(for: policy)
                        SettingsChoiceCard(
                            title: policy.displayName,
                            symbol: policySymbol(for: policy),
                            topHex: colors.top,
                            bottomHex: colors.bottom,
                            isSelected: env.settings.preferences.externalNavigationDefault == policy
                        ) {
                            env.settings.setExternalNavigationDefault(policy)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("默认策略")
            }

            Section {
                SettingsInputRow(title: String(localized: "网站域名", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), prompt: "example.com", text: $newHost, keyboard: .URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Picker("例外策略", selection: $newPolicy) {
                    ForEach(ExternalNavigationAppOpenPolicy.allCases) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .pickerStyle(.segmented)

                SettingsSolidButton(
                    title: String(localized: "添加例外规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "plus",
                    tone: .tinted,
                    compact: true,
                    action: addRule
                )
                .disabled(newHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(newHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            } header: {
                Text("添加例外")
            }

            if !env.settings.preferences.externalNavigationRules.isEmpty {
                Section {
                    ForEach(env.settings.preferences.externalNavigationRules) { rule in
                        Menu {
                            ForEach(ExternalNavigationAppOpenPolicy.allCases) { policy in
                                Button(policy.displayName) {
                                    env.settings.setExternalNavigationRule(host: rule.host, policy: policy)
                                }
                            }
                        } label: {
                            HStack {
                                Text(rule.host)
                                    .foregroundStyle(.primary)
                                Spacer()
                                SettingsStatusCapsule(
                                    text: rule.policy.displayName,
                                    color: policyColor(for: rule.policy)
                                )
                            }
                        }
                    }
                    .onDelete { offsets in
                        env.settings.update { preferences in
                            preferences.externalNavigationRules.remove(atOffsets: offsets)
                        }
                    }
                } header: {
                    Text("网站例外")
                }
            }

            Section {
                if env.externalNavigationAudit.records.isEmpty {
                    Text("还没有外部应用跳转记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(env.externalNavigationAudit.records.prefix(80))) { record in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: outcomeSymbol(for: record.outcome))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(outcomeColor(for: record.outcome))
                                .frame(width: 22)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(record.targetAppName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.primaryText)
                                    SettingsStatusCapsule(
                                        text: record.outcome.displayName,
                                        color: outcomeColor(for: record.outcome)
                                    )
                                }
                                Text("\(record.sourceHost.isEmpty ? "当前网页" : record.sourceHost) · \(record.isUniversalLink ? "通用链接" : "\(record.scheme)://")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            Text(record.createdAt.formatted(date: .numeric, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }

                    Button(role: .destructive) {
                        confirmClearingAudit = true
                    } label: {
                        SettingsActionLabel(title: String(localized: "清除跳转记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "trash", isDestructive: true)
                    }
                }
            } header: {
                Text("最近跳转记录")
            }
        }
        .navigationTitle("外部应用跳转")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .alert("清除跳转记录？", isPresented: $confirmClearingAudit) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { env.externalNavigationAudit.clear() }
        } message: {
            Text("将移除此设备上的外部应用跳转记录。")
        }
    }

    private func policyDescription(_ policy: ExternalNavigationAppOpenPolicy) -> String {
        switch policy {
        case .block:
            return "阻止：拦截第三方 App 协议并将支持的通用链接强制留在 Vela 内打开。"
        case .ask:
            return "询问：网页尝试唤起外部 App 或通用链接跳转时弹窗确认，支持记住单个网站。"
        case .allow:
            return "允许：允许网页直接唤起已安装的第三方 App；未安装时通用链接自动回退浏览器内打开。"
        }
    }

    private func policySymbol(for policy: ExternalNavigationAppOpenPolicy) -> String {
        switch policy {
        case .ask: return "questionmark.circle.fill"
        case .allow: return "arrow.up.forward.app.fill"
        case .block: return "hand.raised.fill"
        }
    }

    private func policyColors(for policy: ExternalNavigationAppOpenPolicy) -> (top: UInt32, bottom: UInt32) {
        switch policy {
        case .ask: return (0x3B82F6, 0x2563EB)
        case .allow: return (0x10B981, 0x059669)
        case .block: return (0xEF4444, 0xDC2626)
        }
    }

    private func policyColor(for policy: ExternalNavigationAppOpenPolicy) -> Color {
        switch policy {
        case .ask: return Color(uiColor: .systemBlue)
        case .allow: return Color(uiColor: .systemGreen)
        case .block: return Color(uiColor: .systemRed)
        }
    }

    private func outcomeSymbol(for outcome: ExternalNavigationOutcome) -> String {
        switch outcome {
        case .opened: return "arrow.up.forward.app.fill"
        case .blocked: return "hand.raised.fill"
        case .stayedInBrowser: return "safari.fill"
        case .failedNotInstalled: return "exclamationmark.triangle.fill"
        }
    }

    private func outcomeColor(for outcome: ExternalNavigationOutcome) -> Color {
        switch outcome {
        case .opened: return Color(uiColor: .systemGreen)
        case .blocked: return Color(uiColor: .systemRed)
        case .stayedInBrowser: return Color(uiColor: .systemBlue)
        case .failedNotInstalled: return Color(uiColor: .systemOrange)
        }
    }

    private func addRule() {
        let host = newHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/")
            .first
            .map(String.init) ?? ""
        guard !host.isEmpty else { return }
        env.settings.setExternalNavigationRule(host: host, policy: newPolicy)
        newHost = ""
    }
}

// MARK: - Clear data

/// Clearing is one action over
/// several stores, because clearing some and not others leaves the user
/// believing more was removed than actually was.
struct ClearDataView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    @State private var clearHistory = true
    @State private var clearCookies = true
    @State private var clearCache = true
    @State private var clearBookmarks = false
    @State private var showConfirm = false
    @State private var isClearing = false
    @State private var didClear = false

    private var selectedItems: [String] {
        [
            clearHistory ? "浏览历史与搜索记录" : nil,
            clearCookies ? "Cookie 与网站数据" : nil,
            clearCache ? "缓存" : nil,
            clearBookmarks ? "书签" : nil
        ].compactMap { $0 }
    }

    var body: some View {
        List {
            // MARK: Unified Current Data Strip
            Section {
                SettingsMetricStrip(items: [
                    SettingsMetricItem(title: String(localized: "历史记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(env.history.entryCount)"),
                    SettingsMetricItem(title: String(localized: "书签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(env.bookmarks.allBookmarks.count)"),
                    SettingsMetricItem(title: String(localized: "下载记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(env.downloads.tasks.count)")
                ])
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("当前数据")
            }

            // MARK: Native Selectable Checklist with Live Counts
            Section {
                clearOptionRow(
                    title: String(localized: "历史与搜索记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    countText: "\(env.history.entryCount) 条",
                    symbol: "clock.arrow.circlepath",
                    tint: palette.accent,
                    isSelected: $clearHistory
                )

                clearOptionRow(
                    title: String(localized: "Cookie 与网站数据", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    countText: nil,
                    symbol: "cylinder.split.1x2.fill",
                    tint: Color(uiColor: .systemOrange),
                    isSelected: $clearCookies
                )

                clearOptionRow(
                    title: String(localized: "网页缓存", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    countText: nil,
                    symbol: "internaldrive.fill",
                    tint: Color(uiColor: .systemIndigo),
                    isSelected: $clearCache
                )

                clearOptionRow(
                    title: String(localized: "全部书签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    countText: "\(env.bookmarks.allBookmarks.count) 项",
                    symbol: "bookmark.slash.fill",
                    tint: Color(uiColor: .systemRed),
                    isDestructive: true,
                    isSelected: $clearBookmarks
                )
            } header: {
                Text("选择要清除的项目")
            }

            // MARK: Flat Destructive Action Button
            Section {
                VStack(spacing: 10) {
                    SettingsSolidButton(
                        title: isClearing ? String(localized: "正在清除…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "立即清除所选数据", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "trash",
                        tone: .destructive,
                        isLoading: isClearing
                    ) {
                        showConfirm = true
                    }
                    .disabled(isClearing || selectedItems.isEmpty)
                    .opacity(selectedItems.isEmpty ? 0.45 : 1)

                    if didClear {
                        Label("已完成清除", systemImage: "checkmark.circle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color(uiColor: .systemGreen))
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .navigationTitle("清除浏览数据")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .onAppear {
            env.history.reload()
        }
        .alert("确认清除？", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive, action: performClear)
        } message: {
            Text("将清除：\(selectedItems.joined(separator: "、"))。此操作无法撤销。")
        }
    }

    private func clearOptionRow(
        title: String,
        countText: String?,
        symbol: String,
        tint: Color,
        isDestructive: Bool = false,
        isSelected: Binding<Bool>
    ) -> some View {
        let checkTint = isDestructive ? Color(uiColor: .systemRed) : palette.accent
        return Button {
            BrowserHaptics.selection()
            isSelected.wrappedValue.toggle()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(colorScheme == .dark ? 0.18 : 0.10))
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

                Text(title)
                    .font(.body)
                    .foregroundStyle(palette.primaryText)

                Spacer(minLength: 8)

                if let countText {
                    Text(countText)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                }

                Image(systemName: isSelected.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(isSelected.wrappedValue ? checkTint : Color(uiColor: .tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isClearing)
        .accessibilityAddTraits(isSelected.wrappedValue ? .isSelected : [])
    }

    private func performClear() {
        isClearing = true
        didClear = false
        Task {
            if clearHistory {
                env.history.removeAll()
            }
            if clearBookmarks {
                env.bookmarks.clearRoot(.toolbar)
                env.bookmarks.clearRoot(.other)
            }
            if clearCookies || clearCache {
                await env.services.clearWebsiteData(includeSiteData: clearCookies, includeCache: clearCache)
            }
            isClearing = false
            didClear = true
        }
    }
}

// MARK: - Downloads

struct DownloadSettingsView: View {
    @Environment(AppEnvironment.self) private var env

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    ForEach(DownloadDirectoryPreference.allCases) { preference in
                        SettingsChoiceCard(
                            title: preference.displayName,
                            symbol: "folder.fill",
                            topHex: 0x0EA5E9,
                            bottomHex: 0x0284C7,
                            isSelected: env.settings.downloadSettings.directoryPreference == preference
                        ) {
                            env.settings.updateDownloadSettings { $0.directoryPreference = preference }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("保存位置")
            }

            Section {
                SettingsToggleRow(
                    title: String(localized: "下载前询问", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "questionmark.app.fill",
                    isOn: Binding(
                        get: { env.settings.downloadSettings.confirmBeforeDownload },
                        set: { value in env.settings.updateDownloadSettings { $0.confirmBeforeDownload = value } }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "完成后移除", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "checkmark.circle.fill",
                    tint: Color(uiColor: .systemGreen),
                    isOn: Binding(
                        get: { env.settings.downloadSettings.autoRemoveCompleted },
                        set: { value in env.settings.updateDownloadSettings { $0.autoRemoveCompleted = value } }
                    )
                )
            } header: {
                Text("行为")
            }

            Section {
                SettingsToggleRow(
                    title: String(localized: "分片多连接下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "bolt.horizontal.fill",
                    tint: Color(uiColor: .systemBlue),
                    isOn: Binding(
                        get: { env.settings.downloadSettings.usesSegmentedDownloads },
                        set: { value in
                            env.settings.updateDownloadSettings { $0.segmentedDownloadsEnabled = value }
                        }
                    )
                )

                SettingsPickerRow(
                    title: String(localized: "单文件分片数", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "square.split.2x2",
                    tint: Color(uiColor: .systemIndigo),
                    selection: Binding(
                        get: { env.settings.downloadSettings.segmentCount },
                        set: { value in
                            env.settings.updateDownloadSettings { $0.segmentsPerDownload = value }
                        }
                    ),
                    isDisabled: !env.settings.downloadSettings.usesSegmentedDownloads
                ) {
                    ForEach(1...8, id: \.self) { count in
                        Text("\(count) 段").tag(count)
                    }
                }

                SettingsPickerRow(
                    title: String(localized: "同时下载数", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.down.to.line.compact",
                    tint: Color(uiColor: .systemTeal),
                    selection: Binding(
                        get: { env.settings.downloadSettings.maxConcurrentDownloadCount },
                        set: { value in
                            env.settings.updateDownloadSettings { $0.maxConcurrentDownloads = value }
                        }
                    )
                ) {
                    ForEach(1...4, id: \.self) { count in
                        Text("\(count) 个").tag(count)
                    }
                }
            } header: {
                Text("传输")
            }
        }
        .navigationTitle("下载")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }
}
