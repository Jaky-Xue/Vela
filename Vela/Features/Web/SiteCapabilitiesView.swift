import SwiftUI

/// Page-specific controls live behind the address badge, outside the menu grid.
struct SiteCapabilitiesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    var tab: BrowserTabState

    private var url: URL? { URL(string: tab.url) }
    private var host: String { url?.host ?? "" }

    private var scripts: [InstalledUserScriptState] {
        guard env.settings.preferences.allowsUserScripts(for: tab.privacyMode), let url else { return [] }
        return env.userScripts.scripts.filter {
            $0.enabled && (UserScriptMatcher.matches($0, url: url) || env.webCoordinator.hasScriptFrame(id: $0.id, tabId: tab.id))
        }
    }

    private var trackingStatus: String {
        let level = env.settings.preferences.webSecurity.trackingProtection
        guard level != .off else { return "已关闭" }
        if env.settings.contentBlocker.isExcepted(host: host) { return "站点放行" }
        return env.services.contentBlocker.trackingLevelInForce == level ? level.displayName : String(localized: "准备中", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    }

    private var sitePermissionSummary: PermissionHostSummary {
        env.permissionAudit.summary(forHost: host)
    }

    private var externalRuleValue: ExternalNavigationAppOpenPolicy? {
        env.settings.preferences.externalNavigationRules.first {
            $0.host == host.lowercased()
        }?.policy
    }

    var body: some View {
        List {
            Section {
                Label(host.isEmpty ? String(localized: "当前页面", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : host, systemImage: url?.scheme == "https" ? "lock" : "globe")
                if tab.privacyMode == .private { Label("无痕会话", systemImage: "eyeglasses") }
            }

            if !host.isEmpty {
                sitePermissionsSection
                externalNavigationSection
            }

            pageProtectionSection
            pageScriptsSection

            Section {
                Button("刷新页面", systemImage: "arrow.clockwise") {
                    _ = env.tabManager.reload(tab: tab)
                    dismiss()
                }
            }
        }
        .settingsList()
        .navigationTitle("站点详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }

    private var sitePermissionsSection: some View {
        let summary = sitePermissionSummary
        return Section {
            HStack {
                Text("权限调用计数")
                Spacer()
                Text(summary.totalCount > 0 ? "共 \(summary.totalCount) 次（允许 \(summary.allowedCount) / 拒绝 \(summary.deniedCount)）" : String(localized: "暂无调用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(SitePermissionKind.allCases) { kind in
                let stored = env.settings.preferences.sitePermissionRule(host: host, kind: kind)
                let count = summary.countsByKind[kind] ?? 0
                Picker(selection: Binding<String>(
                    get: { stored?.rawValue ?? "default" },
                    set: { newValue in
                        if newValue == "default" {
                            env.settings.setSitePermissionRule(nil, host: host, kind: kind)
                        } else if let rule = SitePermissionRule(rawValue: newValue) {
                            env.settings.setSitePermissionRule(rule, host: host, kind: kind)
                        }
                    }
                )) {
                    Text("默认（\(env.settings.preferences.sitePermissions[kind].displayName)）").tag("default")
                    Text("询问").tag(SitePermissionRule.ask.rawValue)
                    Text("允许").tag(SitePermissionRule.allow.rawValue)
                    Text("拒绝").tag(SitePermissionRule.block.rawValue)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbolName)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(kind.displayName)
                        if count > 0 {
                            SettingsStatusCapsule(text: "\(count) 次", color: Color(uiColor: .secondaryLabel))
                        }
                    }
                }
            }

            NavigationLink("查看权限柱状图与全部明细") {
                SitePermissionsSettingsView()
            }
        } header: {
            Text("网站权限")
        }
    }

    private var externalNavigationSection: some View {
        Section {
            Picker(selection: Binding<String>(
                get: { externalRuleValue?.rawValue ?? "default" },
                set: { newValue in
                    let normalized = host.lowercased()
                    if newValue == "default" {
                        env.settings.update { prefs in
                            prefs.externalNavigationRules.removeAll { $0.host == normalized }
                        }
                    } else if let policy = ExternalNavigationAppOpenPolicy(rawValue: newValue) {
                        env.settings.setExternalNavigationRule(host: normalized, policy: policy)
                    }
                }
            )) {
                Text("跟随默认（\(env.settings.preferences.externalNavigationDefault.displayName)）").tag("default")
                Text("阻止").tag(ExternalNavigationAppOpenPolicy.block.rawValue)
                Text("询问").tag(ExternalNavigationAppOpenPolicy.ask.rawValue)
                Text("允许").tag(ExternalNavigationAppOpenPolicy.allow.rawValue)
            } label: {
                Label("外部应用跳转", systemImage: "arrow.up.forward.app")
            }
        } header: {
            Text("跳转策略")
        }
    }

    private var pageProtectionSection: some View {
        Section("页面保护") {
            LabeledContent("过滤状态", value: !env.settings.contentBlocker.enabled ? "已关闭" : env.settings.contentBlocker.isExcepted(host: host) ? "站点放行" : env.services.contentBlocker.isReady ? "已就绪" : "准备中")
            LabeledContent("跟踪保护", value: trackingStatus)
            NavigationLink("过滤管理") { ContentBlockerSettingsView() }
            Toggle("暂停隐藏", isOn: Binding(get: { (env.settings.manualElementHide.pausedHosts ?? []).contains(host) }, set: { paused in
                env.settings.updateManualElementHide {
                    var hosts = Set($0.pausedHosts ?? [])
                    if paused { hosts.insert(host) } else { hosts.remove(host) }
                    $0.pausedHosts = Array(hosts).sorted()
                }
                env.webCoordinator.applyManualElementHides(to: env.tabManager.webView(for: tab.id), host: host)
            }))
            NavigationLink("隐藏元素") { ElementHideSettingsView() }
            Toggle("站点放行", isOn: Binding(get: { env.settings.contentBlocker.whitelistedHosts.contains(host) }, set: { value in
                env.settings.updateContentBlocker {
                    $0.whitelistedHosts.removeAll { $0 == host }
                    if value { $0.whitelistedHosts.append(host) }
                }
                env.applyContentBlockerSettings()
            }))
        }
    }

    private var pageScriptsSection: some View {
        Section("页面脚本") {
            if tab.privacyMode == .private { Text("无痕停用脚本") }
            else if !env.settings.preferences.userScriptsEnabled { Text("脚本已关闭") }
            else if scripts.isEmpty { Text("暂无匹配脚本") }
            ForEach(scripts) { script in
                if !script.runAt.injectsOnLoad {
                    Button { env.webCoordinator.runMenuScript(id: script.id, tabId: tab.id); dismiss() } label: {
                        Label(script.displayName, systemImage: "play.circle")
                    }
                } else {
                    LabeledContent(script.displayName, value: env.webCoordinator.hasScriptFrame(id: script.id, tabId: tab.id) ? "已匹配" : "等待刷新")
                }
            }
            ForEach(env.overlays.userScriptMenuCommands.filter { $0.tabId == tab.id }) { command in
                Button { env.webCoordinator.runUserScriptMenuCommand(command); dismiss() } label: {
                    VStack(alignment: .leading) { Text(command.name); Text(command.scriptName).font(.caption).foregroundStyle(.secondary) }
                }
            }
            ForEach(env.overlays.userScriptRuntimeErrors.filter { $0.key.hasPrefix(tab.id + "|") }.sorted { $0.key < $1.key }, id: \.key) { item in
                DisclosureGroup("运行异常") { Text(item.value).font(.footnote) }
            }
        }
    }
}
