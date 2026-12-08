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

// MARK: - Site permissions

struct SitePermissionsSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @State private var confirmClearingAudit = false

    private var siteRules: [SitePermissionSiteRule] {
        env.settings.preferences.sitePermissionRules ?? []
    }

    var body: some View {
        List {
            Section {
                ForEach(SitePermissionKind.allCases) { kind in
                    Picker(kind.displayName, selection: Binding(
                        get: { env.settings.preferences.sitePermissions[kind] },
                        set: { value in env.settings.setSitePermissionDefault(value, kind: kind) }
                    )) {
                        Text(SitePermissionRule.ask.displayName).tag(SitePermissionRule.ask)
                        Text(SitePermissionRule.allow.displayName).tag(SitePermissionRule.allow)
                        Text(SitePermissionRule.block.displayName).tag(SitePermissionRule.block)
                    }
                    .pickerStyle(.menu)
                }
            } header: {
                Text("默认行为")
            }

            Section {
                if siteRules.isEmpty {
                    Text("还没有按网站保存的权限")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(siteRules) { rule in
                        HStack(spacing: 10) {
                            Image(systemName: rule.kind.symbolName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.host)
                                    .font(.subheadline)
                                Text(rule.kind.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 6)
                            Text(rule.rule.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(rule.rule == .allow ? .green : .red)
                            Button(role: .destructive) {
                                env.settings.removeSitePermissionRule(id: rule.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color(uiColor: .systemRed))
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除这条权限")
                        }
                    }
                }
            } header: {
                Text("按网站保存")
            }

            Section {
                if env.permissionAudit.records.isEmpty {
                    Text("还没有访问记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(env.permissionAudit.records.prefix(100))) { record in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: record.kind.symbolName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(record.decision == .allowed ? .green : .red)
                                .frame(width: 22)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.host)
                                    .font(.subheadline)
                                Text("\(record.kind.displayName) · \(record.decision.displayName) · \(record.scope.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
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
                        SettingsActionLabel(title: "清除访问记录", systemImage: "trash", isDestructive: true)
                    }
                }
            } header: {
                Text("访问记录")
            }

            Section {
                Label("相机、麦克风与定位", systemImage: "camera")
            } header: {
                Text("系统权限")
            }
        }
        .navigationTitle("网站权限")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .alert("清除访问记录？", isPresented: $confirmClearingAudit) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { env.permissionAudit.clear() }
        } message: {
            Text("将移除此设备上的网站权限访问记录。")
        }
    }
}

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
                    Text("还没有隐藏任何元素")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
    @State private var newHost = ""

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
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("默认策略")
            }

            Section {
                HStack(spacing: 10) {
                    SettingsInputRow(title: "网站域名", prompt: "example.com", text: $newHost, keyboard: .URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SettingsSolidButton(
                        title: "添加",
                        symbol: "plus",
                        tone: .accent,
                        compact: true,
                        action: addRule
                    )
                    .frame(width: 92)
                    .disabled(newHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(newHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                }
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
                                Text(rule.policy.displayName)
                                    .foregroundStyle(.secondary)
                                    .font(.subheadline)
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
        }
        .navigationTitle("外部应用跳转")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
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

    private func addRule() {
        let host = newHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/")
            .first
            .map(String.init) ?? ""
        guard !host.isEmpty else { return }
        env.settings.setExternalNavigationRule(host: host, policy: .ask)
        newHost = ""
    }
}

// MARK: - Clear data

/// Clearing is one action over
/// several stores, because clearing some and not others leaves the user
/// believing more was removed than actually was.
struct ClearDataView: View {
    @Environment(AppEnvironment.self) private var env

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

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: Current Data Metrics
            Section {
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    SettingsMetricCard(
                        title: "历史记录",
                        value: "\(env.history.entryCount)",
                        symbol: "clock.fill",
                        topHex: 0x3B82F6,
                        bottomHex: 0x2563EB
                    )
                    SettingsMetricCard(
                        title: "书签",
                        value: "\(env.bookmarks.allBookmarks.count)",
                        symbol: "bookmark.fill",
                        topHex: 0xF59E0B,
                        bottomHex: 0xD97706
                    )
                    SettingsMetricCard(
                        title: "下载记录",
                        value: "\(env.downloads.tasks.count)",
                        symbol: "arrow.down.circle.fill",
                        topHex: 0x10B981,
                        bottomHex: 0x059669
                    )
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("当前数据")
            }

            // MARK: Selectable Category Cards
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsQuickToggleCard(
                        title: "历史与搜索",
                        symbol: "clock.arrow.circlepath",
                        topHex: 0x3B82F6,
                        bottomHex: 0x2563EB,
                        isOn: clearHistory,
                        isDisabled: isClearing
                    ) {
                        clearHistory.toggle()
                    }

                    SettingsQuickToggleCard(
                        title: "Cookie 与数据",
                        symbol: "cylinder.split.1x2.fill",
                        topHex: 0xF97316,
                        bottomHex: 0xEA580C,
                        isOn: clearCookies,
                        isDisabled: isClearing
                    ) {
                        clearCookies.toggle()
                    }

                    SettingsQuickToggleCard(
                        title: "网页缓存",
                        symbol: "internaldrive.fill",
                        topHex: 0x8B5CF6,
                        bottomHex: 0x7C3AED,
                        isOn: clearCache,
                        isDisabled: isClearing
                    ) {
                        clearCache.toggle()
                    }

                    SettingsQuickToggleCard(
                        title: "全部书签",
                        symbol: "bookmark.slash.fill",
                        topHex: 0xEF4444,
                        bottomHex: 0xDC2626,
                        isOn: clearBookmarks,
                        isDisabled: isClearing
                    ) {
                        clearBookmarks.toggle()
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("选择要清除的项目")
            }

            // MARK: Solid Red Action Button
            Section {
                VStack(spacing: 10) {
                    SettingsSolidButton(
                        title: isClearing ? "正在清除…" : "立即清除所选数据",
                        symbol: "trash.fill",
                        tone: .destructive,
                        isLoading: isClearing
                    ) {
                        showConfirm = true
                    }
                    .disabled(isClearing || selectedItems.isEmpty)
                    .opacity(selectedItems.isEmpty ? 0.45 : 1)

                    if didClear {
                        SettingsStatusCapsule(
                            text: "已完成清除",
                            color: Color(velaHex: 0x16A34A),
                            symbol: "checkmark.circle.fill"
                        )
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .navigationTitle("清除浏览数据")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .onAppear {
            // The counts come from the published history list, which is no
            // longer refreshed on every page load.
            env.history.reload()
        }
        .alert("确认清除？", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive, action: performClear)
        } message: {
            Text("将清除：\(selectedItems.joined(separator: "、"))。此操作无法撤销。")
        }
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
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("保存位置")
            }

            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsQuickToggleCard(
                        title: "下载前询问",
                        symbol: "questionmark.app.fill",
                        topHex: 0x3B82F6,
                        bottomHex: 0x2563EB,
                        isOn: env.settings.downloadSettings.confirmBeforeDownload
                    ) {
                        env.settings.updateDownloadSettings { $0.confirmBeforeDownload.toggle() }
                    }

                    SettingsQuickToggleCard(
                        title: "完成后移除",
                        symbol: "checkmark.circle.fill",
                        topHex: 0x10B981,
                        bottomHex: 0x059669,
                        isOn: env.settings.downloadSettings.autoRemoveCompleted
                    ) {
                        env.settings.updateDownloadSettings { $0.autoRemoveCompleted.toggle() }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("行为")
            }

            Section {
                Toggle("分片多连接下载", isOn: Binding(
                    get: { env.settings.downloadSettings.usesSegmentedDownloads },
                    set: { value in
                        env.settings.updateDownloadSettings { $0.segmentedDownloadsEnabled = value }
                    }
                ))

                Picker("每个文件的分片数", selection: Binding(
                    get: { env.settings.downloadSettings.segmentCount },
                    set: { value in
                        env.settings.updateDownloadSettings { $0.segmentsPerDownload = value }
                    }
                )) {
                    ForEach(1...8, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .disabled(!env.settings.downloadSettings.usesSegmentedDownloads)

                Picker("同时下载数量", selection: Binding(
                    get: { env.settings.downloadSettings.maxConcurrentDownloadCount },
                    set: { value in
                        env.settings.updateDownloadSettings { $0.maxConcurrentDownloads = value }
                    }
                )) {
                    ForEach(1...4, id: \.self) { count in
                        Text("\(count)").tag(count)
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
