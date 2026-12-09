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
                    SettingsPickerRow(
                        title: kind.displayName,
                        subtitle: kind.requestSummary,
                        symbol: kind.symbolName,
                        tint: permissionTint(for: kind),
                        selection: Binding(
                            get: { env.settings.preferences.sitePermissions[kind] },
                            set: { value in env.settings.setSitePermissionDefault(value, kind: kind) }
                        )
                    ) {
                        Text(SitePermissionRule.ask.displayName).tag(SitePermissionRule.ask)
                        Text(SitePermissionRule.allow.displayName).tag(SitePermissionRule.allow)
                        Text(SitePermissionRule.block.displayName).tag(SitePermissionRule.block)
                    }
                }
            } header: {
                Text("默认行为")
            }

            Section {
                if siteRules.isEmpty {
                    SettingsEmptyStateView(
                        symbol: "lock.shield",
                        title: "还没有按网站保存的权限",
                        subtitle: "在网页请求权限时选择「以后对这个网站都这样」，对应规则会出现在这里。"
                    )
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
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 12) {
                        SettingsActionLabel(title: "前往 iOS 系统设置管理权限", systemImage: "gear")
                        Spacer()
                        Image(systemName: "arrow.up.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } header: {
                Text("系统权限")
            } footer: {
                Text("相机、麦克风与定位的系统级授权由 iOS 单独管理。")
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

    private func permissionTint(for kind: SitePermissionKind) -> Color {
        switch kind {
        case .camera: return Color(uiColor: .systemBlue)
        case .microphone: return Color(uiColor: .systemOrange)
        case .location: return Color(uiColor: .systemGreen)
        case .sensor: return Color(uiColor: .systemIndigo)
        case .clipboard: return Color(uiColor: .systemTeal)
        case .notification: return Color(uiColor: .systemRed)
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
                    SettingsEmptyStateView(
                        symbol: "eye.slash",
                        title: "还没有隐藏任何元素",
                        subtitle: "浏览网页时在菜单中选择「隐藏元素」，点选不需要的横幅或模块即可自动记住并屏蔽。"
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
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("默认策略")
            } footer: {
                Text("控制网页尝试唤起第三方 App 时的默认行为；可为常用站点单独添加例外。")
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
                    SettingsMetricItem(title: "历史记录", value: "\(env.history.entryCount)"),
                    SettingsMetricItem(title: "书签", value: "\(env.bookmarks.allBookmarks.count)"),
                    SettingsMetricItem(title: "下载记录", value: "\(env.downloads.tasks.count)")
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
                    title: "历史与搜索记录",
                    subtitle: "清除已访问页面与搜索历史",
                    countText: "\(env.history.entryCount) 条",
                    symbol: "clock.arrow.circlepath",
                    tint: palette.accent,
                    isSelected: $clearHistory
                )

                clearOptionRow(
                    title: "Cookie 与网站数据",
                    subtitle: "清除登录状态与站点本地存储",
                    countText: nil,
                    symbol: "cylinder.split.1x2.fill",
                    tint: Color(uiColor: .systemOrange),
                    isSelected: $clearCookies
                )

                clearOptionRow(
                    title: "网页缓存",
                    subtitle: "释放图片与静态资源缓存空间",
                    countText: nil,
                    symbol: "internaldrive.fill",
                    tint: Color(uiColor: .systemIndigo),
                    isSelected: $clearCache
                )

                clearOptionRow(
                    title: "全部书签",
                    subtitle: "移除本机所有收藏与书签文件夹",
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
                        title: isClearing ? "正在清除…" : "立即清除所选数据",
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
        subtitle: String,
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
                        .fill(tint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(palette.primaryText)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                }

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
                    title: "下载前询问",
                    subtitle: "开始保存前先确认文件名与下载任务",
                    symbol: "questionmark.app.fill",
                    isOn: Binding(
                        get: { env.settings.downloadSettings.confirmBeforeDownload },
                        set: { value in env.settings.updateDownloadSettings { $0.confirmBeforeDownload = value } }
                    )
                )

                SettingsToggleRow(
                    title: "完成后移除",
                    subtitle: "下载成功后自动从任务列表清理记录",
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
                    title: "分片多连接下载",
                    subtitle: "将大文件切分为多个并发连接以提升下载速度",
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
                    title: "每个文件的分片数",
                    subtitle: "服务器支持断点续传时使用的并发段数",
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
                    title: "同时下载数量",
                    subtitle: "队列中允许并行下载的最大任务数",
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
