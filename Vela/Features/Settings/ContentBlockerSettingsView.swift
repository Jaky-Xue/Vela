//
//  ContentBlockerSettingsView.swift
//  Vela
//
//  Native iOS Ad & Tracker Blocker settings: native master toggle row,
//  unified hairline-divided rule metric strip, flat layered action buttons,
//  and clean whitelist management.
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

    var body: some View {
        List {
            // MARK: Master Switch
            Section {
                SettingsToggleRow(
                    title: String(localized: "广告与跟踪器拦截", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "hand.raised.fill",
                    tint: Color(uiColor: .systemGreen),
                    isOn: Binding(
                        get: { settings.enabled },
                        set: { value in
                            env.settings.updateContentBlocker { $0.enabled = value }
                            env.applyContentBlockerSettings()
                        }
                    )
                )
            }

            // MARK: Unified Rule Metrics & Actions
            Section {
                VStack(spacing: 12) {
                    SettingsMetricStrip(items: [
                        SettingsMetricItem(title: String(localized: "拦截规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: ruleCountText),
                        SettingsMetricItem(title: String(localized: "元素隐藏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(blocker.hiddenRuleCount)"),
                        SettingsMetricItem(title: String(localized: "跳过规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(blocker.skippedRuleCount)")
                    ])

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: String(localized: "过滤规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "line.3.horizontal.decrease.circle",
                            tone: .accent,
                            compact: true
                        ) {
                            showFilterSources = true
                        }

                        SettingsSolidButton(
                            title: blocker.isCompiling ? String(localized: "编译中…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "更新规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "arrow.clockwise",
                            tone: .tinted,
                            isLoading: blocker.isCompiling,
                            compact: true
                        ) {
                            blocker.prepare()
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("规则概览")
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
                if settings.whitelistedHosts.isEmpty {
                    Text("暂未添加放行网站")
                        .font(.footnote)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                } else {
                    ForEach(settings.whitelistedHosts, id: \.self) { host in
                        HStack(spacing: 10) {
                            SiteIconView(host: host, size: 22)
                            Text(host)
                                .font(.body)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("已放行")
                                .font(.footnote)
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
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
                        title: String(localized: "添加网站", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "plus",
                        tone: .tinted,
                        compact: true
                    ) {
                        newHost = ""
                        showAddHost = true
                    }

                    if let host = activeHost, !isWhitelisted(host) {
                        SettingsSolidButton(
                            title: String(localized: "放行当前站", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "checkmark.circle",
                            tone: .secondary,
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
                    SettingsInputRow(title: String(localized: "网站域名", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), prompt: "example.com", text: $newHost, keyboard: .URL)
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
