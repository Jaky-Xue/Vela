//
//  ProxySettingsView.swift
//  Vela
//
//  设置 ▸ 应用内代理: manages HTTP CONNECT / HTTPS / SOCKS5 proxy profiles
//  using iOS 17+ native `ProxyConfiguration` without NetworkExtension.
//

import SwiftUI

struct ProxySettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var editingProfile: ProxyProfile?
    @State private var showingNewProfile = false
    @State private var testFeedback: ProxyProbeResult?
    @State private var isTestingActive = false

    private var proxySettings: AppProxySettings {
        env.proxy.proxySettings
    }

    var body: some View {
        List {
            Section {
                SettingsToggleRow(
                    title: "启用应用内代理",
                    subtitle: proxySettings.isEffectivelyEnabled
                        ? (proxySettings.activeProfile?.endpointSummary ?? "已开启")
                        : "仅影响 Vela 内的网页与网络请求，不改动系统代理",
                    symbol: "network",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { proxySettings.enabled },
                        set: { env.proxy.setEnabled($0) }
                    ),
                    isDisabled: proxySettings.profiles.isEmpty
                )

                SettingsToggleRow(
                    title: "同时用于下载、订阅与同步",
                    subtitle: "让分片下载、过滤规则订阅、WebDAV 和搜索建议也走代理",
                    symbol: "arrow.triangle.2.circlepath",
                    tint: Color(uiColor: .systemBlue),
                    isOn: Binding(
                        get: { proxySettings.applyToAppServices },
                        set: { env.proxy.setApplyToAppServices($0) }
                    ),
                    isDisabled: proxySettings.profiles.isEmpty
                )
            } header: {
                Text("状态")
            } footer: {
                Text("基于 iOS 17 原生代理能力，无需 VPN 描述文件或 NetworkExtension。切换配置后对新建立的连接立即生效，已打开的网页可刷新以切换线路。")
            }

            Section {
                if proxySettings.profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("还没有代理配置")
                            .font(.body.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("支持连接到本机或局域网中的 HTTP、HTTPS、SOCKS5 代理端口。")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(proxySettings.profiles) { profile in
                        let selected = proxySettings.activeProfile?.id == profile.id
                        HStack(spacing: 12) {
                            Button {
                                BrowserHaptics.selection()
                                env.proxy.selectProfile(id: profile.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundStyle(selected ? palette.accent : Color(uiColor: .tertiaryLabel))

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(profile.displayName)
                                                .font(.body.weight(selected ? .semibold : .regular))
                                                .foregroundStyle(palette.primaryText)
                                                .lineLimit(1)
                                            SettingsStatusCapsule(
                                                text: profile.protocolType.displayName,
                                                color: selected ? palette.accent : Color(uiColor: .secondaryLabel)
                                            )
                                        }
                                        Text("\(profile.cleanedHost):\(profile.port) · \(profile.routingMode.displayName)")
                                            .font(.caption)
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                editingProfile = profile
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 34, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑 \(profile.displayName)")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                env.proxy.deleteProfile(id: profile.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                SettingsSolidButton(
                    title: "添加代理配置",
                    symbol: "plus",
                    tone: .tinted,
                    compact: true
                ) {
                    showingNewProfile = true
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            } header: {
                Text("代理配置")
            }

            if let active = proxySettings.activeProfile {
                Section {
                    SettingsSolidButton(
                        title: isTestingActive ? "正在测试连通性…" : "测试当前配置连通性",
                        symbol: "bolt.horizontal.circle",
                        tone: .accent,
                        isLoading: isTestingActive,
                        compact: true
                    ) {
                        testActiveProfile(active)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                    if let testFeedback {
                        HStack(spacing: 8) {
                            Image(systemName: testFeedback.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(testFeedback.isSuccess ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                            Text(testFeedback.summaryText)
                                .font(.footnote)
                                .foregroundStyle(testFeedback.isSuccess ? palette.primaryText : Color(uiColor: .systemRed))
                        }
                    }
                } header: {
                    Text("连通性诊断")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("支持 HTTP CONNECT、HTTPS 与 SOCKS5 代理，以及按域名绕过或仅代理指定域名。")
                    Text("不内置 Shadowsocks / VMess / WireGuard 等协议客户端，也不执行自定义 PAC 脚本；如需使用这类协议，可指向本机或局域网客户端暴露的 HTTP / SOCKS5 端口。")
                }
                .font(.footnote)
                .foregroundStyle(palette.secondaryText)
            } header: {
                Text("说明")
            }
        }
        .navigationTitle("应用内代理")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .sheet(isPresented: $showingNewProfile) {
            NavigationStack {
                ProxyProfileEditorView(
                    initialProfile: ProxyProfile(),
                    initialPassword: "",
                    isNew: true
                )
            }
            .browserAmbientSheet()
        }
        .sheet(item: $editingProfile) { profile in
            NavigationStack {
                ProxyProfileEditorView(
                    initialProfile: profile,
                    initialPassword: env.proxy.password(forProfileId: profile.id),
                    isNew: false
                )
            }
            .browserAmbientSheet()
        }
    }

    private func testActiveProfile(_ profile: ProxyProfile) {
        isTestingActive = true
        testFeedback = nil
        let password = env.proxy.password(forProfileId: profile.id)
        Task { @MainActor in
            let result = await env.proxy.testProxy(profile: profile, password: password)
            testFeedback = result
            isTestingActive = false
        }
    }
}

private struct ProxyProfileEditorView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    let initialProfile: ProxyProfile
    let isNew: Bool

    @State private var name: String
    @State private var protocolType: ProxyProtocol
    @State private var host: String
    @State private var portText: String
    @State private var requiresAuth: Bool
    @State private var username: String
    @State private var password: String
    @State private var routingMode: ProxyRoutingMode
    @State private var bypassText: String
    @State private var matchText: String
    @State private var errorMessage: String?
    @State private var testResult: ProxyProbeResult?
    @State private var isTesting = false

    private let threeColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    init(initialProfile: ProxyProfile, initialPassword: String, isNew: Bool) {
        self.initialProfile = initialProfile
        self.isNew = isNew
        _name = State(initialValue: initialProfile.name)
        _protocolType = State(initialValue: initialProfile.protocolType)
        _host = State(initialValue: initialProfile.host)
        _portText = State(initialValue: String(initialProfile.port))
        _requiresAuth = State(initialValue: initialProfile.requiresAuth)
        _username = State(initialValue: initialProfile.username)
        _password = State(initialValue: initialPassword)
        _routingMode = State(initialValue: initialProfile.routingMode)
        _bypassText = State(initialValue: initialProfile.bypassDomains.joined(separator: "\n"))
        _matchText = State(initialValue: initialProfile.matchDomains.joined(separator: "\n"))
    }

    private func buildCandidate() -> ProxyProfile {
        ProxyProfile(
            id: initialProfile.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            protocolType: protocolType,
            host: host,
            port: Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
            requiresAuth: requiresAuth,
            username: username,
            routingMode: routingMode,
            bypassDomains: AppProxyBuilder.parseDomainList(bypassText),
            matchDomains: AppProxyBuilder.parseDomainList(matchText),
            updatedAt: Date()
        )
    }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    ForEach(ProxyProtocol.allCases) { proto in
                        SettingsSelectionChip(
                            title: proto.displayName,
                            isSelected: protocolType == proto
                        ) {
                            let oldDefault = String(protocolType.defaultPort)
                            protocolType = proto
                            if portText.trimmingCharacters(in: .whitespaces).isEmpty || portText == oldDefault {
                                portText = String(proto.defaultPort)
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("协议")
            }

            Section {
                TextField("名称（可选，如家庭代理）", text: $name)
                TextField("服务器地址（如 127.0.0.1 或 proxy.example.com）", text: $host)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("端口（1–65535）", text: $portText)
                    .keyboardType(.numberPad)
            } header: {
                Text("服务器")
            }

            Section {
                Toggle("需要身份认证", isOn: $requiresAuth)
                    .tint(palette.accent)
                if requiresAuth {
                    TextField("用户名", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                }
            } header: {
                Text("身份认证")
            } footer: {
                if requiresAuth {
                    Text("密码仅加密保存在本机钥匙串中，不随配置同步。")
                }
            }

            Section {
                Picker("分流方式", selection: $routingMode) {
                    ForEach(ProxyRoutingMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(routingMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)

                if routingMode == .global {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("绕过域名（每行一个或逗号分隔）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        TextEditor(text: $bypassText)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(minHeight: 88)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("仅以下域名走代理（每行一个，如 example.com、*.github.com）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        TextEditor(text: $matchText)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(minHeight: 88)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
            } header: {
                Text("域名分流")
            }

            Section {
                SettingsSolidButton(
                    title: isTesting ? "正在测试…" : "测试连接",
                    symbol: "network",
                    tone: .tinted,
                    isLoading: isTesting,
                    compact: true
                ) {
                    runTest()
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                if let testResult {
                    HStack(spacing: 8) {
                        Image(systemName: testResult.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(testResult.isSuccess ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                        Text(testResult.summaryText)
                            .font(.footnote)
                            .foregroundStyle(testResult.isSuccess ? palette.primaryText : Color(uiColor: .systemRed))
                    }
                }

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(Color(uiColor: .systemRed))
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: .systemRed))
                    }
                }
            }

            if !isNew {
                Section {
                    SettingsSolidButton(
                        title: "删除此配置",
                        symbol: "trash",
                        tone: .destructiveTinted,
                        compact: true
                    ) {
                        env.proxy.deleteProfile(id: initialProfile.id)
                        dismiss()
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
            }
        }
        .navigationTitle(isNew ? "添加代理" : "编辑代理")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
            }
        }
    }

    private func runTest() {
        errorMessage = nil
        testResult = nil
        isTesting = true
        let candidate = buildCandidate()
        let currentPassword = password
        Task { @MainActor in
            let result = await env.proxy.testProxy(profile: candidate, password: currentPassword)
            testResult = result
            isTesting = false
        }
    }

    private func save() {
        errorMessage = nil
        let candidate = buildCandidate()
        do {
            try env.proxy.saveProfile(candidate, password: password)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
