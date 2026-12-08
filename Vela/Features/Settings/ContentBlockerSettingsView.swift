//
//  ContentBlockerSettingsView.swift
//  Vela
//
//  Visual dashboard for Ad & Tracker Blocker: master switch card, 3-column
//  rule metrics, solid colored action buttons, and compact whitelist manager.
//

import SwiftUI
import UIKit

struct ContentBlockerSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    private var settings: ContentBlockerSettings { env.settings.contentBlocker }
    private var blocker: ContentBlocker { env.services.contentBlocker }

    @State private var newHost = ""
    @State private var showAddHost = false
    @State private var showFilterSources = false

    private var activeHost: String? {
        guard let tab = env.tabManager.activeTab,
              let host = URL(string: tab.url)?.host,
              !host.isEmpty else { return nil }
        return host
    }

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: Master Switch + Metric Dashboard
            Section {
                VStack(spacing: 12) {
                    SettingsQuickToggleCard(
                        title: "广告与跟踪器拦截",
                        symbol: "hand.raised.fill",
                        topHex: 0x22C55E,
                        bottomHex: 0x15803D,
                        isOn: settings.enabled
                    ) {
                        env.settings.updateContentBlocker { $0.enabled.toggle() }
                        env.applyContentBlockerSettings()
                    }

                    LazyVGrid(columns: threeColumns, spacing: 10) {
                        SettingsMetricCard(
                            title: "拦截规则",
                            value: ruleCountText,
                            symbol: "shield.fill",
                            topHex: 0x22C55E,
                            bottomHex: 0x15803D
                        )
                        SettingsMetricCard(
                            title: "元素隐藏",
                            value: "\(blocker.hiddenRuleCount)",
                            symbol: "eye.slash.fill",
                            topHex: 0x6366F1,
                            bottomHex: 0x4F46E5
                        )
                        SettingsMetricCard(
                            title: "跳过规则",
                            value: "\(blocker.skippedRuleCount)",
                            symbol: "forward.fill",
                            topHex: 0xF59E0B,
                            bottomHex: 0xD97706
                        )
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: "过滤规则",
                            symbol: "line.3.horizontal.decrease.circle.fill",
                            tone: .solid(topHex: 0x3B82F6, bottomHex: 0x2563EB),
                            compact: true
                        ) {
                            showFilterSources = true
                        }

                        SettingsSolidButton(
                            title: blocker.isCompiling ? "编译中…" : "更新规则",
                            symbol: "arrow.clockwise",
                            tone: .solid(topHex: 0x10B981, bottomHex: 0x059669),
                            isLoading: blocker.isCompiling,
                            compact: true
                        ) {
                            blocker.prepare()
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if let error = blocker.lastError, !error.isEmpty {
                Section {
                    DisclosureGroup("错误详情") {
                        Text(error).font(.footnote)
                    }
                }
            }

            // MARK: Whitelist
            Section {
                if !settings.whitelistedHosts.isEmpty {
                    ForEach(settings.whitelistedHosts, id: \.self) { host in
                        HStack(spacing: 10) {
                            SiteIconView(host: host, size: 22)
                            Text(host)
                                .font(.subheadline)
                            Spacer(minLength: 0)
                            SettingsStatusCapsule(text: "放行", color: Color(velaHex: 0xF59E0B))
                        }
                    }
                    .onDelete { offsets in
                        let current = settings.whitelistedHosts
                        let removing = offsets.compactMap { index in
                            current.indices.contains(index) ? current[index] : nil
                        }
                        env.settings.updateContentBlocker { preferences in
                            preferences.whitelistedHosts.removeAll { removing.contains($0) }
                        }
                        env.applyContentBlockerSettings()
                    }
                }

                HStack(spacing: 10) {
                    SettingsSolidButton(
                        title: "添加网站",
                        symbol: "plus",
                        tone: .accent,
                        compact: true
                    ) {
                        newHost = ""
                        showAddHost = true
                    }

                    if let host = activeHost, !isWhitelisted(host) {
                        SettingsSolidButton(
                            title: "放行当前站",
                            symbol: "checkmark.circle.fill",
                            tone: .solid(topHex: 0xF59E0B, bottomHex: 0xD97706),
                            compact: true
                        ) {
                            addActiveSite()
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("不拦截的网站")
            }
        }
        .navigationTitle("广告拦截")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .navigationDestination(isPresented: $showFilterSources) {
            FilterSourcesSettingsView()
        }
        .sheet(isPresented: $showAddHost) {
            NavigationStack {
                List {
                    SettingsInputRow(title: "网站域名", prompt: "example.com", text: $newHost, keyboard: .URL)
                    if !newHost.isEmpty && normalizedNewHost == nil {
                        Text("域名无效").foregroundStyle(.orange)
                    }
                }
                .settingsList()
                .navigationTitle("添加网站")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showAddHost = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") {
                            addEnteredSite()
                            showAddHost = false
                        }
                        .disabled(!canAddEnteredSite)
                    }
                }
            }
        }
    }

    private var ruleCountText: String {
        if blocker.isReady { return "\(blocker.ruleCount)" }
        if blocker.isCompiling { return "…" }
        return "0"
    }

    private func isWhitelisted(_ host: String?) -> Bool {
        guard let host else { return false }
        return settings.isExcepted(host: host)
    }

    private var normalizedNewHost: String? {
        let normalized = BrowserSiteHost.normalize(newHost)
        guard !normalized.isEmpty,
              !normalized.contains(" "),
              normalized == "localhost" || normalized.contains(".") else {
            return nil
        }
        return normalized
    }

    private var canAddEnteredSite: Bool {
        guard let host = normalizedNewHost else { return false }
        return !settings.isExcepted(host: host)
    }

    private func addEnteredSite() {
        guard let host = normalizedNewHost, !settings.isExcepted(host: host) else { return }
        addSite(host)
        newHost = ""
    }

    private func addActiveSite() {
        guard let host = activeHost else { return }
        addSite(host)
    }

    private func addSite(_ rawHost: String) {
        let normalized = BrowserSiteHost.normalize(rawHost)
        guard !normalized.isEmpty else { return }
        env.settings.updateContentBlocker { preferences in
            if !preferences.whitelistedHosts.contains(normalized) {
                preferences.whitelistedHosts.append(normalized)
            }
        }
        env.applyContentBlockerSettings()
    }
}
